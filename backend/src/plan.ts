interface PlanDay {
  date: string;
  title: string;
  intensity: string;
  minutes?: number;
  sport?: string;
}

interface PlanValidation {
  editableDates: string[];
  originalDays: PlanDay[];
  trainingDays?: number;
  intensityLimits: Record<string, "rest" | "easy">;
  // Whether this edits an existing week. A new week can still carry locked days (race-plan runs), so
  // "no original days" no longer means "new week". Older clients omit it; for them it is original-days-empty.
  adjustment?: boolean;
}

const intensities = new Set(["rest", "easy", "moderate", "hard"]);
const sports = new Set(["running", "strength", "cycling", "swimming", "ball", "yoga", "walking", "mobility"]);
const dayPattern = /^\d{4}-\d{2}-\d{2}$/;
const titleSegments = new Intl.Segmenter(undefined, { granularity: "grapheme" });

// Match the title Swift displays and compares. Foundation also trims U+200B.
function planTitle(value: string): string {
  const title = value.replace(/^[\p{White_Space}\u200b]+|[\p{White_Space}\u200b]+$/gu, "").normalize();
  if (title.length <= 48) return title;
  let length = 0;
  for (const { index } of titleSegments.segment(title)) {
    if (length++ === 48) return title.slice(0, index);
  }
  return title;
}

export function planValidation(value: unknown): PlanValidation | undefined {
  if (!value || typeof value !== "object") return undefined;
  const { editableDates, originalDays, trainingDays, intensityLimits = {}, adjustment } = value as Partial<PlanValidation>;
  if (!Array.isArray(editableDates) || editableDates.length < 1 || editableDates.length > 7 ||
      !editableDates.every((day) => typeof day === "string" && dayPattern.test(day)) ||
      new Set(editableDates).size !== editableDates.length || !Array.isArray(originalDays) ||
      originalDays.length > 7 || !originalDays.every((day) =>
        day && typeof day.date === "string" && dayPattern.test(day.date) &&
        typeof day.title === "string" && intensities.has(day.intensity)) ||
      (trainingDays !== undefined && (!Number.isInteger(trainingDays) || trainingDays < 0 || trainingDays > 7)) ||
      !intensityLimits || typeof intensityLimits !== "object" || Array.isArray(intensityLimits) ||
      Object.entries(intensityLimits).some(([date, limit]) =>
        !editableDates.includes(date) || (limit !== "rest" && limit !== "easy")) ||
      (adjustment !== undefined && typeof adjustment !== "boolean")) {
    return undefined;
  }
  return { editableDates, originalDays, trainingDays, intensityLimits, adjustment };
}

// "unchanged": a valid adjustment that keeps every editable day as it was. The app says the plan
// already fits instead of reporting a failure; the request is refunded like an invalid plan.
export type PlanCheck = "ok" | "unchanged" | "invalid";

export function checkPlan(days: unknown, validation: PlanValidation | undefined): PlanCheck {
  if (!Array.isArray(days)) return "invalid";
  // Older clients only send the model prompt.
  if (!validation) return days.length > 0 ? "ok" : "invalid";

  const { editableDates, originalDays, trainingDays, intensityLimits, adjustment } = validation;
  const allowed = new Set(editableDates);
  const original = new Map(originalDays.map((day) => [day.date, day]));
  const proposed = new Map<string, PlanDay>();
  for (const value of days) {
    const day = value as Partial<PlanDay> | null;
    if (!day || typeof day.date !== "string") return "invalid";
    if (!allowed.has(day.date) && original.has(day.date)) continue;
    if (!allowed.has(day.date) || proposed.has(day.date) || !day.intensity || !intensities.has(day.intensity)) {
      return "invalid";
    }
    const title = typeof day.title === "string" ? planTitle(day.title) : "";
    if (!title) return "invalid";
    const rest = day.intensity === "rest";
    if (!rest && (typeof day.minutes !== "number" || !Number.isInteger(day.minutes) || day.minutes < 1 || day.minutes > 300)) {
      return "invalid";
    }
    proposed.set(day.date, {
      date: day.date, title, intensity: day.intensity,
      minutes: rest ? undefined : day.minutes,
      sport: !rest && typeof day.sport === "string" && sports.has(day.sport) ? day.sport : undefined,
    });
  }

  // A new plan must fill every editable day. An adjustment is told to return only the days it changes, so an
  // empty list (or only locked days) means "keep the original": it is checked below like any other result.
  if (!(adjustment ?? original.size > 0) && proposed.size !== allowed.size) return "invalid";
  const changed = new Set<string>();
  for (const [date, day] of proposed) {
    const old = original.get(date);
    if (old?.intensity === "rest" && day.intensity === "rest") continue;
    if (!old || old.title.normalize() !== day.title || old.intensity !== day.intensity || old.minutes !== day.minutes ||
        (day.sport && old.sport !== day.sport)) {
      changed.add(date);
    }
  }

  // An unchanged plan still has to satisfy the request (day count, weather limits) before it counts as "unchanged".
  const result = [...new Map([...original, ...proposed]).values()].sort((a, b) => a.date.localeCompare(b.date));
  const count = result.filter((day) => day.intensity !== "rest").length;
  if ((result.length >= 7 && count === result.length) || (trainingDays !== undefined && count !== trainingDays)) {
    return "invalid";
  }
  const broken = result.some((day, index) => {
    const limit = intensityLimits[day.date];
    if (limit && day.intensity !== "rest" && day.intensity !== limit) return true;
    const previous = result[index - 1];
    return previous?.intensity === "hard" && day.intensity === "hard" &&
      (changed.has(previous.date) || changed.has(day.date)) &&
      Date.parse(day.date) - Date.parse(previous.date) === 86_400_000;
  });
  if (broken) return "invalid";
  return changed.size === 0 ? "unchanged" : "ok";
}
