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
        // 日期按日历日折成 UTC 0 点再上传：各设备读盘时会折回本机时区，不统一的话
        // 不同时区的两台设备拉下来再传上去，内容总对不上，会来回重传
        let utc = DayKey.gregorianUTC
        let data = data.canonical(from: calendar, to: utc)

        for (name, days) in Dictionary(grouping: data.days, by: { SyncName.days($0.dayKey(in: utc)) }) {
            payloads[name] = SyncCoding.encode(DaysChunk(days: days.sorted { $0.dayKey(in: utc) < $1.dayKey(in: utc) }))
        }
        for (name, letters) in Dictionary(grouping: data.letters, by: { SyncName.letters($0.resolvedWeekEndKey(in: utc)) }) {
            payloads[name] = SyncCoding.encode(LettersChunk(letters: letters.sorted { $0.resolvedWeekEndKey(in: utc) < $1.resolvedWeekEndKey(in: utc) }))
        }
        for (name, months) in Dictionary(grouping: data.months, by: { SyncName.months($0.month) }) {
            payloads[name] = SyncCoding.encode(MonthsChunk(months: months.sorted { $0.month < $1.month }))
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
        _ data: SyncData, local: [String: SyncRecord], remote: [SyncRecord], today: Date,
        calendar: Calendar = .current
    ) -> SyncData {
        var result = data
        for record in remote {
            let name = record.name
            if SyncName.isDays(name) {
                if let chunk = SyncCoding.decode(DaysChunk.self, from: record.payload) {
                    result.days = mergeDays(result.days, chunk.days, today: today, calendar: calendar)
                }
            } else if SyncName.isLetters(name) {
                if let chunk = SyncCoding.decode(LettersChunk.self, from: record.payload) {
                    result.letters = mergeLetters(result.letters, chunk.letters, calendar: calendar)
                }
            } else if SyncName.isMonths(name) {
                if let chunk = SyncCoding.decode(MonthsChunk.self, from: record.payload) {
                    result.months = mergeMonths(result.months, chunk.months)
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
                    if let chunk = SyncCoding.decode(ValueChunk<WeekPlan>.self, from: record.payload) {
                        result.plan = chunk.value?.reanchored(to: calendar)
                    }
                case SyncName.condition:
                    if let chunk = SyncCoding.decode(ValueChunk<ConditionSpan>.self, from: record.payload) {
                        result.condition = chunk.value?.reanchored(to: calendar)
                    }
                default:
                    break // 以后新加的记录类型，旧版本不认识就跳过
                }
            }
        }
        return result
    }

    /// 每天记录按日历日 `DayKey` 合并（跨时区不拆重复记录）。
    /// - 底子：默认用本地的（健康摘要以本机读到的为准）。本地这天只是占位，用云端的；
    ///   过去的日子本地没有那句话而云端有，也用云端的（新装后补回当天看到的样子，过去的日子本来就不再改写）。
    ///   今天不看那句话：改完标记后那句话会先作废再重写，作废的空档里不能拿云端较旧的摘要换掉本机的。
    /// - 体感、心情、近期状态、练完作为一组，看 `userEditedAt` 谁新；取消也算一次修改，不会被旧值带回来
    static func mergeDays(
        _ local: [DayRecord], _ remote: [DayRecord], today: Date, calendar: Calendar = .current
    ) -> [DayRecord] {
        let todayKey = DayKey(today, calendar: calendar)
        // 两边都按本机时区折算、补齐主键，摘要才比得出「一样」
        var byKey = Dictionary(local.map { ($0.dayKey(in: calendar), $0.reanchored(to: calendar)) }, uniquingKeysWith: { $1 })
        for rawTheirs in remote {
            let theirs = rawTheirs.reanchored(to: calendar)
            let key = theirs.dayKey(in: calendar)
            guard let mine = byKey[key] else {
                byKey[key] = theirs
                continue
            }
            let useTheirsAsBase = (mine.awaitingHealthSummary == true && theirs.awaitingHealthSummary != true)
                || (key < todayKey && mine.copy == nil && theirs.copy != nil)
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
            byKey[key] = merged
        }
        return byKey.values.sorted { $0.dayKey(in: calendar) < $1.dayKey(in: calendar) }
    }

    /// 来信按周（周日日历日 `DayKey`）合并：同一周两封时留 AI 写的，都是或都不是就留先写的；收藏看 `starUpdatedAt` 谁新
    static func mergeLetters(
        _ local: [Letter], _ remote: [Letter], calendar: Calendar = .current
    ) -> [Letter] {
        var byWeek = Dictionary(local.map { ($0.resolvedWeekEndKey(in: calendar), $0.reanchored(to: calendar)) }, uniquingKeysWith: { $1 })
        for rawTheirs in remote {
            let theirs = rawTheirs.reanchored(to: calendar)
            let key = theirs.resolvedWeekEndKey(in: calendar)
            guard let mine = byWeek[key] else {
                byWeek[key] = theirs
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
            byWeek[key] = kept
        }
        return byWeek.values.sorted { $0.resolvedWeekEndKey(in: calendar) > $1.resolvedWeekEndKey(in: calendar) }
    }

    /// 月度回顾按月合并：同一个月两份时留 AI 写的，都是或都不是就留先写的
    static func mergeMonths(_ local: [MonthReview], _ remote: [MonthReview]) -> [MonthReview] {
        var byMonth = Dictionary(local.map { ($0.month, $0) }, uniquingKeysWith: { $1 })
        for theirs in remote {
            guard let mine = byMonth[theirs.month] else {
                byMonth[theirs.month] = theirs
                continue
            }
            if mine.isAI != theirs.isAI {
                byMonth[theirs.month] = mine.isAI ? mine : theirs
            } else {
                byMonth[theirs.month] = mine.createdAt <= theirs.createdAt ? mine : theirs
            }
        }
        return byMonth.values.sorted { $0.month > $1.month }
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

extension SyncData {
    /// 把按日历日存的几类日期从 `local` 时区的 0 点折到 `target` 时区的 0 点（旧记录先按本地补上日期主键）
    func canonical(from local: Calendar, to target: Calendar) -> SyncData {
        var data = self
        data.days = days.map { $0.reanchored(to: local).reanchored(to: target) }
        data.letters = letters.map { $0.reanchored(to: local).reanchored(to: target) }
        data.plan = plan?.reanchored(to: local).reanchored(to: target)
        data.condition = condition?.reanchored(to: local).reanchored(to: target)
        return data
    }
}
