import { createHash } from "node:crypto";

// The scheduled jobs live in this note at the workspace root, one top-level list item per job.
export const scheduleNote = "定时任务.md";

// Times are Beijing time, which has no daylight saving.
const offset = 8 * 3600_000;
const dayLength = 86400_000;

// Lunar years from the Hong Kong Observatory's conversion tables: first day, leap month (0 when none), and the length of
// each month in order, the leap month after its namesake, 1 for 30 days and 0 for 29. Node's own Chinese calendar put
// the 2027 Lunar New Year on 7 February instead of the 6th, so it is not used.
const lunarYears: [string, number, string][] = [
  ["2025-01-29", 6, "1010010101110"], ["2026-02-17", 0, "101001001110"], ["2027-02-06", 0, "110100100110"],
  ["2028-01-26", 5, "1110100100110"], ["2029-02-13", 0, "110101010011"], ["2030-02-03", 0, "010110101010"],
  ["2031-01-23", 3, "0110101101010"], ["2032-02-11", 0, "100101101101"], ["2033-01-31", 11, "0100101011101"],
  ["2034-02-19", 0, "010010101101"], ["2035-02-08", 0, "101001001101"], ["2036-01-28", 6, "1101001001011"],
  ["2037-02-15", 0, "110100100101"], ["2038-02-04", 0, "110101010010"], ["2039-01-24", 5, "1101101010100"],
  ["2040-02-12", 0, "101101011010"], ["2041-02-01", 0, "010101101101"], ["2042-01-22", 2, "0100101011011"],
  ["2043-02-10", 0, "010010011011"], ["2044-01-30", 7, "1010010010111"], ["2045-02-17", 0, "101001001011"],
  ["2046-02-06", 0, "101010100101"], ["2047-01-26", 5, "1011010100101"], ["2048-02-14", 0, "011011010010"],
  ["2049-02-02", 0, "101011011010"], ["2050-01-23", 3, "0101010110110"], ["2051-02-11", 0, "100100110111"],
  ["2052-02-01", 8, "0100100101111"], ["2053-02-19", 0, "010010010111"], ["2054-02-08", 0, "011001001011"],
  ["2055-01-28", 6, "0110101001010"], ["2056-02-15", 0, "111010100101"], ["2057-02-04", 0, "011010101010"],
  ["2058-01-24", 4, "1010101101100"], ["2059-02-12", 0, "101010101110"], ["2060-02-02", 0, "100100101110"],
];

type Day = { year: number; month: number; day: number; weekday: number; serial: number };

export type Job = {
  // Identifies the job across reads; editing its time, kind or text makes it a new job, pausing it does not.
  key: string;
  line: number;
  when: string;
  action: "发" | "做";
  // What lists call the job, written 「…」 after 发 or 做. It is no part of the key, so naming a job keeps what it has fired.
  name?: string;
  text: string;
  paused: boolean;
  minute: number;
  matches: (day: Day) => boolean;
  occurrences?: number[];
  render?: (day: Day) => string;
};

// Evaluates any dynamic day placeholders (`{天数}`, `{周年}`, `{剩余天数}`) for the firing day.
export function jobText(job: Job, time: number): string {
  return job.render ? job.render(dayAt(midnightOf(time))) : job.text;
}

export const digest = (text: string) => createHash("sha256").update(text).digest("hex").slice(0, 24);

const serialOf = (year: number, month: number, day: number) => Date.UTC(year, month - 1, day) / dayLength;

function dayAt(midnight: number): Day {
  const date = new Date(midnight + offset);
  return { year: date.getUTCFullYear(), month: date.getUTCMonth() + 1, day: date.getUTCDate(), weekday: date.getUTCDay(),
    serial: Math.round((midnight + offset) / dayLength) };
}

// The instant of Beijing midnight on the day that contains `time`.
const midnightOf = (time: number) => Math.floor((time + offset) / dayLength) * dayLength - offset;

function lunarOf(serial: number) {
  let index = lunarYears.length - 1;
  while (index >= 0 && serialOf(...lunarYears[index]![0].split("-").map(Number) as [number, number, number]) > serial) index--;
  if (index < 0) return;
  const [start, leap, lengths] = lunarYears[index]!;
  let rest = serial - serialOf(...start.split("-").map(Number) as [number, number, number]);
  for (let position = 0; position < lengths.length; position++) {
    const length = lengths[position] === "1" ? 30 : 29;
    if (rest < length) {
      const month = leap && position >= leap ? position : position + 1;
      return { month, leap: Boolean(leap) && position === leap, day: rest + 1, length };
    }
    rest -= length;
  }
}

const weekdays = "日一二三四五六";
const weekday = (name: string) => name === "天" ? 0 : weekdays.indexOf(name);
const chineseNumber = (text: string) => {
  const digits = "一二三四五六七八九";
  if (/^\d+$/u.test(text)) return Number(text);
  const tens = text.startsWith("廿") ? 2 : text.startsWith("三十") ? 3 : text.startsWith("二十") ? 2 : text.startsWith("十") ? 1 : 0;
  const unit = text.replace(/^(初|廿|二十|三十|十)/u, "");
  if (text === "十" || text === "初十") return 10;
  if (tens && !unit) return tens * 10;
  const value = digits.indexOf(unit) + 1;
  return value ? tens * 10 + value : NaN;
};
const lunarMonths: Record<string, number> = { 正: 1, 冬: 11, 腊: 12 };

function validDate(year: number, month: number, day: number) {
  const date = new Date(Date.UTC(year, month - 1, day));
  return date.getUTCMonth() === month - 1 && date.getUTCDate() === day;
}

type RuleResult = { matches: (day: Day) => boolean; dates?: number[]; render?: (text: string, day: Day) => string };

// The day part of a job's time, without spaces. Returns how to recognise its days, or why it is not understood.
function rule(when: string): RuleResult | string {
  let match: RegExpExecArray | null;
  if (when === "每天") return { matches: () => true };
  if ((match = /^每周([一二三四五六日天](?:[、,，][一二三四五六日天])*)$/u.exec(when))) {
    const days = new Set(match[1]!.split(/[、,，]/u).map(weekday));
    return { matches: day => days.has(day.weekday) };
  }
  if ((match = /^每月(\d{1,2})日$/u.exec(when))) {
    const date = Number(match[1]);
    if (date < 1 || date > 31) return "没有这一天";
    return { matches: day => day.day === date };
  }
  if ((match = /^每年(\d{1,2})月(\d{1,2})日$/u.exec(when))) {
    const [month, date] = [Number(match[1]), Number(match[2])];
    if (!validDate(2028, month, date)) return "没有这一天";
    return { matches: day => day.month === month && day.day === date };
  }
  if ((match = /^每年(\d{1,2})月第([1-5一二三四五])个周([一二三四五六日天])$/u.exec(when))) {
    const [month, nth, target] = [Number(match[1]), chineseNumber(match[2]!), weekday(match[3]!)];
    if (month < 1 || month > 12) return "没有这个月";
    return { matches: day => day.month === month && day.weekday === target && Math.ceil(day.day / 7) === nth };
  }
  if ((match = /^每年农历(正|冬|腊|十[一二]|[一二三四五六七八九十]|\d{1,2})月(初[一二三四五六七八九十]|十[一二三四五六七八九]?|二十|廿[一二三四五六七八九]|三十|\d{1,2})日?$/u.exec(when))) {
    const month = lunarMonths[match[1]!] ?? chineseNumber(match[1]!);
    const date = chineseNumber(match[2]!);
    if (!(month >= 1 && month <= 12) || !(date >= 1 && date <= 30)) return "没有这个农历日子";
    // A leap month repeats the month's name but is not that month; a 30th in a short month falls on its last day.
    return {
      matches: day => {
        const lunar = lunarOf(day.serial);
        return Boolean(lunar && !lunar.leap && lunar.month === month && lunar.day === Math.min(date, lunar.length));
      },
    };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})起每天(?:至(\d{4})-(\d{2})-(\d{2}))?$/u.exec(when))) {
    const [year, month, date] = [Number(match[1]), Number(match[2]), Number(match[3])];
    if (!validDate(year, month, date)) return "没有这一天";
    const start = serialOf(year, month, date);
    let end: number | undefined;
    if (match[4]) {
      const [ey, em, ed] = [Number(match[4]), Number(match[5]), Number(match[6])];
      if (!validDate(ey, em, ed)) return "结束日期无效";
      end = serialOf(ey, em, ed);
      if (end < start) return "结束日期早于开始日期";
    }
    return { matches: day => day.serial >= start && (end === undefined || day.serial <= end) };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})起每(\d+)天$/u.exec(when))) {
    const [year, month, date, step] = [Number(match[1]), Number(match[2]), Number(match[3]), Number(match[4])];
    if (!validDate(year, month, date)) return "没有这一天";
    if (step < 1) return "间隔天数必须大于 0";
    const start = serialOf(year, month, date);
    return {
      matches: day => day.serial > start && (day.serial - start) % step === 0,
      render: (text, day) => text.replace(/\{天数\}/gu, String(day.serial - start)),
    };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})起每年$/u.exec(when))) {
    const [year, month, date] = [Number(match[1]), Number(match[2]), Number(match[3])];
    if (!validDate(year, month, date)) return "没有这一天";
    return {
      matches: day => day.year > year && day.month === month && day.day === date,
      render: (text, day) => text.replace(/\{周年\}/gu, String(day.year - year)),
    };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})(?:前(\d+(?:[、,，]\d+)*)天)?$/u.exec(when))) {
    const [year, month, date] = [Number(match[1]), Number(match[2]), Number(match[3])];
    if (!validDate(year, month, date)) return "没有这一天";
    const target = serialOf(year, month, date);
    const dates = [...new Set((match[4] ?? "0").split(/[、,，]/u).map(days => target - Number(days)))].sort((a, b) => a - b);
    return {
      dates,
      matches: day => dates.includes(day.serial),
      render: (text, day) => text.replace(/\{剩余天数\}/gu, String(target - day.serial)),
    };
  }
  return "看不懂这个时间";
}

// Reads the schedule note. Every top-level list item must be a job; anything else in the note is prose and is ignored.
export function parseSchedule(text: string) {
  const jobs: Job[] = [];
  const errors: string[] = [];
  for (const [index, line] of text.split("\n").entries()) {
    if (!/^[-*]\s/u.test(line)) continue;
    const item = /^[-*]\s+(（停）|\(停\))?\s*(.+?)\s*[·・]\s*(发|做)\s*(?:「\s*([^」]*?)\s*」)?\s*[:：]\s*(.+?)\s*$/u.exec(line);
    const fail = (reason: string) => errors.push(`第 ${index + 1} 行${reason}：${line.trim()}`);
    if (!item) {
      fail("不是「时间 · 发：内容」或「时间 · 做：内容」的格式（发或做后面可以带「短名字」）");
      continue;
    }
    const [, paused, rawWhen, action, name, body] = item;
    // The clock is read before spaces are dropped, so "2026-12-01 8:10" cannot run the date into the hour.
    const time = /^(.*?)\s*(\d{1,2})[:：](\d{2})$/u.exec(rawWhen!.trim());
    const hour = Number(time?.[2]), minute = Number(time?.[3]);
    if (!time || hour > 23 || minute > 59) {
      fail("缺少时间（如 08:00）");
      continue;
    }
    const when = rawWhen!.replace(/\s+/gu, "");
    const parsedRule = rule(time[1]!.replace(/\s+/gu, ""));
    if (typeof parsedRule === "string") {
      fail(parsedRule);
      continue;
    }
    jobs.push({
      key: digest(`${when}·${action}：${body}`),
      line: index + 1,
      when: rawWhen!.trim(),
      action: action as Job["action"],
      ...(name ? { name } : {}),
      text: body!,
      paused: Boolean(paused),
      minute: hour * 60 + minute,
      matches: parsedRule.matches,
      ...(parsedRule.dates && { occurrences: parsedRule.dates.map(day => day * dayLength - offset + (hour * 60 + minute) * 60_000) }),
      ...(parsedRule.render ? { render: (day: Day) => parsedRule.render!(body!, day) } : {}),
    });
  }
  return { jobs, errors };
}

// The latest time due in (after, until]. Explicit calendar dates need no search horizon.
export function latest(job: Job, after: number, until: number) {
  if (job.occurrences) return job.occurrences.findLast(time => time > after && time <= until);
  for (let midnight = midnightOf(until), count = 0; midnight + dayLength > after && count < 400; midnight -= dayLength, count++) {
    const time = midnight + job.minute * 60_000;
    if (time > after && time <= until && job.matches(dayAt(midnight))) return time;
  }
}

// The next time due strictly after the given instant.
export function next(job: Job, after: number) {
  if (job.occurrences) return job.occurrences.find(time => time > after);
  for (let midnight = midnightOf(after), count = 0; count < 1100; midnight += dayLength, count++) {
    const time = midnight + job.minute * 60_000;
    if (time > after && job.matches(dayAt(midnight))) return time;
  }
}

// A time as Max reads it: "12 月 5 日 周六 08:00", with the year when it is not this year.
export function when(time: number, now = Date.now()) {
  const day = dayAt(midnightOf(time));
  const clock = new Date(time + offset).toISOString().slice(11, 16);
  const year = day.year === dayAt(midnightOf(now)).year ? "" : `${day.year} 年 `;
  return `${year}${day.month} 月 ${day.day} 日 周${weekdays[day.weekday]} ${clock}`;
}
