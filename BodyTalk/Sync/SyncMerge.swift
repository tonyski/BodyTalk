import Foundation

// MARK: - 本地数据 → 云端记录

enum SyncChunker {
    /// 墓碑留多久：比手动训练保留的天数稍长，过期的删除记录没有意义了
    static let tombstoneDays = ManualWorkout.keepDays + 3

    /// 把本地数据切成记录。和上次同步的同名记录比：内容没变就沿用原来的修改时间，变了就打上 `now`。
    /// `previous` 为空（新装、刚开同步、还没拉过云端）的记录，修改时间记成很早，
    /// 这样首轮合并时云端已有的数据会赢，不会被新装时的空白或默认值盖掉
    static func records(
        from data: SyncData, previous: [String: SyncRecord], now: Date, calendar: Calendar
    ) -> [String: SyncRecord] {
        var payloads: [String: Data] = [:]

        for (name, days) in Dictionary(grouping: data.days, by: { SyncName.days($0.id, calendar: calendar) }) {
            payloads[name] = SyncCoding.encode(DaysChunk(days: days.sorted { $0.id < $1.id }))
        }
        for (name, letters) in Dictionary(grouping: data.letters, by: { SyncName.letters($0.weekEnd, calendar: calendar) }) {
            payloads[name] = SyncCoding.encode(LettersChunk(letters: letters.sorted { $0.weekEnd < $1.weekEnd }))
        }
        payloads[SyncName.profile] = SyncCoding.encode(ValueChunk(value: data.profile))
        payloads[SyncName.memory] = SyncCoding.encode(ValueChunk(value: data.memory))
        payloads[SyncName.plan] = SyncCoding.encode(ValueChunk(value: data.plan))
        payloads[SyncName.condition] = SyncCoding.encode(ValueChunk(value: data.condition))

        let oldManual = previous[SyncName.manual].flatMap { SyncCoding.decode(ManualChunk.self, from: $0.payload) }
        payloads[SyncName.manual] = SyncCoding.encode(manualChunk(local: data.manual, previous: oldManual, now: now))
        let oldIgnored = previous[SyncName.ignored].flatMap { SyncCoding.decode(IgnoredChunk.self, from: $0.payload) }
        payloads[SyncName.ignored] = SyncCoding.encode(ignoredChunk(local: data.ignored, previous: oldIgnored, now: now))

        var records: [String: SyncRecord] = [:]
        for (name, payload) in payloads {
            if let old = previous[name], old.payload == payload {
                records[name] = old
            } else {
                records[name] = SyncRecord(name: name, modifiedAt: previous[name] == nil ? .distantPast : now, payload: payload)
            }
        }
        return records
    }

    /// 上次同步时有、现在本地没了的 id，就是这台设备上删掉的：记进墓碑
    static func manualChunk(local: [ManualWorkout], previous: ManualChunk?, now: Date) -> ManualChunk {
        var deleted = previous?.deleted ?? [:]
        let localIDs = Set(local.map(\.id))
        for item in previous?.items ?? [] where !localIDs.contains(item.id) && deleted[item.id] == nil {
            deleted[item.id] = now
        }
        return ManualChunk(items: local.sorted { $0.id < $1.id }, deleted: pruned(deleted, now: now))
    }

    static func ignoredChunk(local: [String: Date], previous: IgnoredChunk?, now: Date) -> IgnoredChunk {
        var unignored = previous?.unignored ?? [:]
        for id in (previous?.ignored ?? [:]).keys where local[id] == nil {
            unignored[id] = now
        }
        // 又忽略回来的：忽略时间更晚，取消忽略那条作废
        for (id, at) in local where (unignored[id] ?? .distantPast) <= at {
            unignored[id] = nil
        }
        return IgnoredChunk(ignored: local, unignored: pruned(unignored, now: now))
    }

    private static func pruned(_ marks: [String: Date], now: Date) -> [String: Date] {
        let cutoff = now.addingTimeInterval(-Double(tombstoneDays) * 86_400)
        return marks.filter { $0.value >= cutoff }
    }
}

// MARK: - 云端记录 + 本地 → 合并后的本地

enum SyncMerger {
    /// 云端拉到的记录和本地合并，返回合并后应该写回本地的数据。
    /// `local` 是本地当前切好的记录（见 `SyncChunker.records`），整条谁新用谁的几类靠它的修改时间比较
    static func merge(
        _ data: SyncData, local: [String: SyncRecord], remote: [SyncRecord], today: Date
    ) -> SyncData {
        var result = data
        for record in remote {
            let name = record.name
            if SyncName.isDays(name) {
                if let chunk = SyncCoding.decode(DaysChunk.self, from: record.payload) {
                    result.days = mergeDays(result.days, chunk.days, today: today)
                }
            } else if SyncName.isLetters(name) {
                if let chunk = SyncCoding.decode(LettersChunk.self, from: record.payload) {
                    result.letters = mergeLetters(result.letters, chunk.letters)
                }
            } else if name == SyncName.manual {
                if let chunk = SyncCoding.decode(ManualChunk.self, from: record.payload) {
                    let mine = SyncCoding.decode(ManualChunk.self, from: local[name]?.payload ?? Data())
                    result.manual = mergeManual(result.manual, deleted: mine?.deleted ?? [:], remote: chunk)
                }
            } else if name == SyncName.ignored {
                if let chunk = SyncCoding.decode(IgnoredChunk.self, from: record.payload) {
                    let mine = SyncCoding.decode(IgnoredChunk.self, from: local[name]?.payload ?? Data())
                    result.ignored = mergeIgnored(result.ignored, unignored: mine?.unignored ?? [:], remote: chunk)
                }
            } else {
                // 整条谁新用谁：本地这条比云端新（还没传上去的改动）就留本地的
                guard record.modifiedAt > (local[name]?.modifiedAt ?? .distantPast) else { continue }
                switch name {
                case SyncName.profile:
                    if let chunk = SyncCoding.decode(ValueChunk<Profile>.self, from: record.payload) { result.profile = chunk.value }
                case SyncName.memory:
                    if let chunk = SyncCoding.decode(ValueChunk<UserMemory>.self, from: record.payload) { result.memory = chunk.value }
                case SyncName.plan:
                    if let chunk = SyncCoding.decode(ValueChunk<WeekPlan>.self, from: record.payload) { result.plan = chunk.value }
                case SyncName.condition:
                    if let chunk = SyncCoding.decode(ValueChunk<ConditionSpan>.self, from: record.payload) { result.condition = chunk.value }
                default:
                    break // 以后新加的记录类型，旧版本不认识就跳过
                }
            }
        }
        return result
    }

    /// 每天记录按天合并。
    /// - 底子：默认用本地的（健康摘要以本机读到的为准）。本地这天只是占位，用云端的；
    ///   过去的日子本地没有那句话而云端有，也用云端的（新装后补回当天看到的样子，过去的日子本来就不再改写）。
    ///   今天不看那句话：改完标记后那句话会先作废再重写，作废的空档里不能拿云端较旧的摘要换掉本机的。
    /// - 体感、心情、近期状态、练完作为一组，看 `userEditedAt` 谁新；取消也算一次修改，不会被旧值带回来
    static func mergeDays(_ local: [DayRecord], _ remote: [DayRecord], today: Date) -> [DayRecord] {
        var byDate = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for theirs in remote {
            guard let mine = byDate[theirs.id] else {
                byDate[theirs.id] = theirs
                continue
            }
            let useTheirsAsBase = (mine.awaitingHealthSummary == true && theirs.awaitingHealthSummary != true)
                || (theirs.id < today && mine.copy == nil && theirs.copy != nil)
            var merged = useTheirsAsBase ? theirs : mine
            let other = useTheirsAsBase ? mine : theirs
            if (other.userEditedAt ?? .distantPast) > (merged.userEditedAt ?? .distantPast) {
                let before = merged.summary
                merged.userMarks = other.userMarks
                merged.userEditedAt = other.userEditedAt
                if merged.summary == other.summary {
                    // 那边的标记和摘要都对得上，那句话也用那边的
                    merged.copy = other.copy
                    merged.copyIsAI = other.copyIsAI
                    merged.copyLanguage = other.copyLanguage
                } else if merged.summary != before {
                    merged.discardCopy()
                }
            }
            byDate[theirs.id] = merged
        }
        return byDate.values.sorted { $0.id < $1.id }
    }

    /// 来信按周合并：同一周两封时留 AI 写的，都是或都不是就留先写的；收藏看 `starUpdatedAt` 谁新
    static func mergeLetters(_ local: [Letter], _ remote: [Letter]) -> [Letter] {
        var byWeek = Dictionary(local.map { ($0.weekEnd, $0) }, uniquingKeysWith: { $1 })
        for theirs in remote {
            guard let mine = byWeek[theirs.weekEnd] else {
                byWeek[theirs.weekEnd] = theirs
                continue
            }
            var kept: Letter
            if mine.isAI != theirs.isAI {
                kept = mine.isAI ? mine : theirs
            } else {
                kept = mine.createdAt <= theirs.createdAt ? mine : theirs
            }
            let star = (theirs.starUpdatedAt ?? .distantPast) > (mine.starUpdatedAt ?? .distantPast) ? theirs : mine
            kept.isStarred = star.isStarred
            kept.starUpdatedAt = star.starUpdatedAt
            byWeek[theirs.weekEnd] = kept
        }
        return byWeek.values.sorted { $0.weekEnd > $1.weekEnd }
    }

    /// 手动训练按 id 取并集，两边墓碑里的都去掉
    static func mergeManual(_ local: [ManualWorkout], deleted: [String: Date], remote: ManualChunk) -> [ManualWorkout] {
        let gone = Set(deleted.keys).union(remote.deleted.keys)
        var byID = Dictionary(remote.items.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for item in local { byID[item.id] = item }
        return byID.values.filter { !gone.contains($0.id) }.sorted { $0.date < $1.date }
    }

    /// 忽略的训练：同一个 id，忽略和取消忽略看哪个晚
    static func mergeIgnored(_ local: [String: Date], unignored: [String: Date], remote: IgnoredChunk) -> [String: Date] {
        var ignored = local
        for (id, at) in remote.ignored where at > (ignored[id] ?? .distantPast) {
            ignored[id] = at
        }
        let allUnignored = unignored.merging(remote.unignored) { max($0, $1) }
        for (id, at) in allUnignored where (ignored[id] ?? .distantFuture) <= at {
            ignored[id] = nil
        }
        return ignored
    }
}
