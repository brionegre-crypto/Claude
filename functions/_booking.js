// Free 15-minute call booking (/call/). Brian calls the man at the time he picks.
// Open times: Monday to Thursday evenings, Central time, for the next two weeks,
// minus Brian's standing commitments below. Bookings live in the FILES KV
// namespace under "booking:<start time>".
//
// To block a day (travel, family), add it to OFF_DAYS as "YYYY-MM-DD".

import { TZ, centralToUtc, centralDate } from "./_time.js";

export { TZ, centralToUtc };
const DAYS = [1, 2, 3, 4]; // Mon to Thu
const TIMES = ["19:00", "19:20", "19:40", "20:00", "20:20", "20:40"];
export const CALL_MINUTES = 15;
const HORIZON_DAYS = 14;
const MIN_NOTICE_MS = 12 * 3600 * 1000;
export const OFF_DAYS = ["2026-12-24", "2026-12-31"]; // Christmas Eve and New Year's Eve

// Founding Cohort session dates (keep in step with web/site-config.json and the calendar).
export const COHORT_DATES = ["2027-01-21", "2027-01-28", "2027-02-04", "2027-02-11", "2027-02-18", "2027-02-25"]; // moved from Dec 10 on Dec 8, 2026

// Brian's standing commitments (from his calendar), as [from, to) in Central time.
function busy(date, dow, dayOfMonth) {
  const out = [];
  // Founding Cohort: Thursdays 7 to 8 PM, Jan 21 to Feb 25, 2027.
  if (COHORT_DATES.includes(date)) out.push(["19:00", "20:00"]);
  // Club live call: second Tuesday of the month, 7 to 8 PM, from February 2027.
  if (dow === 2 && dayOfMonth >= 8 && dayOfMonth <= 14 && date >= "2027-02-01") out.push(["19:00", "20:00"]);
  return out;
}

// Every open start time (ISO, UTC) from now through the horizon, before removing booked ones.
export function openTimes(now = Date.now()) {
  const out = [];
  for (let i = 0; i <= HORIZON_DAYS; i++) {
    const { y, m, d, dow } = centralDate(now + i * 86400000);
    const date = `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
    if (!DAYS.includes(dow) || OFF_DAYS.includes(date)) continue;
    const blocks = busy(date, dow, d);
    for (const t of TIMES) {
      if (blocks.some(([a, b]) => t >= a && t < b)) continue;
      const [hh, mm] = t.split(":").map(Number);
      const ms = centralToUtc(y, m, d, hh, mm);
      if (ms - now >= MIN_NOTICE_MS) out.push(new Date(ms).toISOString());
    }
  }
  return out;
}

export function label(iso) {
  return new Intl.DateTimeFormat("en-US", { timeZone: TZ, weekday: "long", month: "long", day: "numeric", hour: "numeric", minute: "2-digit" })
    .format(new Date(iso)) + " Central";
}

const icsDate = (ms) => new Date(ms).toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
const icsText = (v) => String(v || "").replace(/[\;,]/g, (c) => "\\" + c).replace(/\r?\n/g, "\\n");

// A calendar file for the call, base64-encoded for a Resend attachment.
export function icsFile({ start, uid, summary, description }) {
  const ms = Date.parse(start);
  const ics = [
    "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Be The Man//Free call//EN", "METHOD:PUBLISH",
    "BEGIN:VEVENT", `UID:${uid}@bethemansystem.com`, `DTSTAMP:${icsDate(Date.now())}`,
    `DTSTART:${icsDate(ms)}`, `DTEND:${icsDate(ms + CALL_MINUTES * 60000)}`,
    `SUMMARY:${icsText(summary)}`, `DESCRIPTION:${icsText(description)}`,
    "BEGIN:VALARM", "TRIGGER:-PT10M", "ACTION:DISPLAY", "DESCRIPTION:Call", "END:VALARM",
    "END:VEVENT", "END:VCALENDAR", "",
  ].join("\r\n");
  const bytes = new TextEncoder().encode(ics);
  let bin = "";
  bytes.forEach((b) => (bin += String.fromCharCode(b)));
  return { filename: "free-call.ics", content: btoa(bin) };
}
