// DM streaks: between the two people in a DM, only seen by them, in that DM. A day counts when both of them write in
// the DM (or join its call) that day. Days go by Belgian time. Each day in a row adds one; a whole day when one of
// them didn't ends it (back to 0). It shows (a flame with its number) from STREAK_SHOWN days in a row.
export const STREAK_SHOWN = 3;

const dayFormat = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Brussels', year: 'numeric', month: '2-digit', day: '2-digit' });

/// The Belgian date at [ms], as 'YYYY-MM-DD'.
export const dayKey = ms => dayFormat.format(new Date(ms));

/// The date before [key] ('YYYY-MM-DD').
export const dayBefore = key => new Date(Date.parse(`${key}T00:00:00Z`) - 86400e3).toISOString().slice(0, 10);

/// The streak after talking on [today]: [days] in a row up to [last] (the last day they talked; null: never).
/// Unchanged when they already talked today.
export function talked({ days, last }, today) {
  if (last === today) return { days, last };
  return { days: last && last === dayBefore(today) ? days + 1 : 1, last: today };
}

/// The streak people see on [today]: still going if they talked today or yesterday (today isn't over yet), else 0.
export const current = ({ days, last }, today) => (last === today || (last && last === dayBefore(today)) ? days : 0);

/// The number shown by their name, or 0 when it isn't shown (under STREAK_SHOWN days).
export const shown = (streak, today) => {
  const days = current(streak, today);
  return days >= STREAK_SHOWN ? days : 0;
};

/// The DM's streak after [userId] wrote in it (or joined its call) on [today]: a day counts once both did.
/// [waiting]/[waitingDay]: who of the two already did on [waitingDay] while the other hadn't yet.
export function dmTalked({ days, last, waiting = null, waitingDay = null }, userId, today) {
  if (last === today) return { days, last, waiting: null, waitingDay: null };
  if (waitingDay === today && waiting && waiting !== userId) return { ...talked({ days, last }, today), waiting: null, waitingDay: null };
  return { days, last, waiting: userId, waitingDay: today };
}
