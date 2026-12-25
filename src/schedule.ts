import { createHash } from "node:crypto";

// The scheduled jobs live in this note at the workspace root, one top-level list item per job.
export const scheduleNote = "定时任务.md";
// A 做 job with nothing to report answers NO_ALERT, perhaps with a note on the same line ("NO_ALERT（仍是 1.3.1）"), and nothing
// is sent (the note says so). What it writes on the lines after is meant for Max and goes without the token: on 2026-12-05
// (#232) "NO_ALERT\n\n顺带一句：原来那个抓取脚本取不到数了…" was silenced whole.
const silent = /^`?NO_ALERT(?!\w)[^\n]*/u;
export const isSilentReply = (text: string) => silent.test(text.trim()) && !text.trim().includes("\n");
export function scheduledReply(text: string) {
  const rest = text.trim().replace(silent, "").trim();
  return silent.test(text.trim()) && rest ? rest : text;
}

// What a 看 job's script printed: the words for Max, and whether a last line DONE says the wait is over.
export function sighting(output: string) {
  const text = output.trim();
  const over = /(?:^|\n)DONE$/u.test(text);
  return { text: over ? text.slice(0, -4).trim() : text, over };
}

// Whether a look has a line the last words told did not. Something gone from a list is no news: a show leaves the cinema's page
// once it has begun.
export function news(text: string, told = "") {
  const known = new Set(told.split("\n"));
  return text.split("\n").some(line => line.trim() && !known.has(line));
}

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

type OccurrenceDay = (serial: number, direction: 1 | -1) => number | undefined;

// The nearest time after (1) or at the latest by (-1) a boundary.
type Occurrence = (boundary: number, direction: 1 | -1) => number | undefined;

type Day = { year: number; month: number; day: number; weekday: number; serial: number };

export type Job = {
  // Identifies the job across reads; editing its time, kind or text makes it a new job, pausing it does not. A 看 job is its
  // script and arguments alone, so one given a new interval or end still knows what it last told Max.
  key: string;
  line: number;
  when: string;
  action: "发" | "做" | "看";
  // What lists call the job, written 「…」 after 发, 做 or 看, and the emoji it may begin with: a reminder that has one marks a
  // day, one without is something for Max to do. Neither is part of the key, so naming a job keeps what it has fired.
  name?: string;
  emoji?: string;
  text: string;
  paused: boolean;
  // Whether it is about one thing, which once done never comes again: a single date, the days before one, or every day with
  // no last day.
  once?: true;
  occurrence: Occurrence;
  render?: (text: string, day: Day) => string;
  // The time in Max's words, for a rule written with a date; the others read as written.
  words?: (now: number) => string;
};

// Evaluates any dynamic day placeholders (`{天数}`, `{周年}`, `{剩余天数}`) for the firing day.
export function jobText(job: Job, time: number): string {
  return fill(job, job.text, time);
}

const fill = (job: Job, text: string, time?: number) =>
  job.render && time !== undefined ? job.render(text, dayAt(midnightOf(time))) : text;

const leadingEmoji = /^(?:\p{RGI_Emoji}|\p{Extended_Pictographic})\s*/v;

// The job in a few words, as it reads at `time`: its name, or the first line of its text.
export const jobTitle = (job: Job, time = next(job, Date.now()) ?? latest(job, -Infinity, Date.now())) =>
  fill(job, job.name ?? job.text.replace(leadingEmoji, "").split("\n")[0]!, time);

// What a text comes to in one line: its first that does not only lead into the next ("12 月 28 日的场次："), without its bullet
// and emoji.
export function gist(text: string) {
  const lines = text.split("\n").map(line => line.replace(/\*\*/gu, "").trim().replace(/^(?:[-*•]\s+|\d+(?:\.\s+|、\s*))/u, "").replace(leadingEmoji, "")).filter(Boolean);
  return lines.find(line => !/[：:]$/u.test(line)) ?? lines[0] ?? "";
}

// The name as the note has it, emoji included.
export const jobLabel = (job: Job) => [...new Set([job.emoji, job.name])].filter(Boolean).join(" ");

export const digest = (text: string) => createHash("sha256").update(text).digest("hex").slice(0, 24);

function serialOf(year: number, month: number, day: number) {
  const date = new Date(0);
  return date.setUTCFullYear(year, month - 1, day) / dayLength;
}

function dayAt(midnight: number): Day {
  const date = new Date(midnight + offset);
  return { year: date.getUTCFullYear(), month: date.getUTCMonth() + 1, day: date.getUTCDate(), weekday: date.getUTCDay(),
    serial: Math.round((midnight + offset) / dayLength) };
}

// The instant of Beijing midnight on the day that contains `time`.
const midnightOf = (time: number) => Math.floor((time + offset) / dayLength) * dayLength - offset;
const dayOf = (serial: number) => dayAt(serial * dayLength - offset);

// "3 月 16 日", with the year when it is not this year.
function dateWords(day: Day, now: number) {
  return `${day.year === dayAt(midnightOf(now)).year ? "" : `${day.year} 年 `}${day.month} 月 ${day.day} 日`;
}

// "2027 年 2 月 1 日起" for a rule that has not begun; once it has, the start goes without saying.
function since(start: number, now: number) {
  return start > dayAt(midnightOf(now)).serial ? `${dateWords(dayOf(start), now)}起` : "";
}

function dated(days: number[]): OccurrenceDay {
  return (from, direction) => direction === 1 ? days.find(day => day >= from) : days.findLast(day => day <= from);
}

// Jump by calendar month (or year for an annual rule). A missing 29th or fifth weekday
// leaves that month empty. Gregorian month shapes repeat over 400 years.
function calendarDay(dateInMonth: (first: number) => number, month?: number, firstYear?: number): OccurrenceDay {
  return (from, direction) => {
    const date = new Date(from * dayLength);
    const year = date.getUTCFullYear();
    if (firstYear !== undefined && direction === -1 && year < firstYear) return;
    let index = Math.max(year, firstYear ?? year) * 12 + (month === undefined ? date.getUTCMonth() : month - 1);
    const step = month === undefined ? 1 : 12;
    for (let months = 0; months < 400 * 12; months += step, index += direction * step) {
      const y = Math.floor(index / 12), m = index - y * 12 + 1;
      if (firstYear !== undefined && y < firstYear) return;
      const first = serialOf(y, m, 1);
      if (!Number.isFinite(first)) return;
      const day = dateInMonth(first);
      if (day < serialOf(y, m + 1, 1) && direction * (day - from) >= 0) return day;
    }
  };
}

function lunarDates(month: number, date: number) {
  return lunarYears.map(([start, leap, lengths]) => {
    const index = month - 1 + Number(leap > 0 && leap < month);
    let serial = Date.parse(start) / dayLength;
    for (let i = 0; i < index; i++) serial += 29 + Number(lengths[i]);
    return serial + Math.min(date, 29 + Number(lengths[index])) - 1;
  });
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
  const date = new Date(serialOf(year, month, day) * dayLength);
  return date.getUTCMonth() === month - 1 && date.getUTCDate() === day;
}

type RuleResult = {
  occurrenceDay: OccurrenceDay;
  once?: true;
  render?: (text: string, day: Day) => string;
  words?: (clock: string, now: number) => string;
};

// The day part of a job's time, without spaces. Returns how to recognise its days, or why it is not understood.
function rule(when: string): RuleResult | string {
  let match: RegExpExecArray | null;
  if (when === "每天") return { occurrenceDay: serial => serial };
  if ((match = /^每周([一二三四五六日天](?:[、,，][一二三四五六日天])*)$/u.exec(when))) {
    const days = match[1]!.split(/[、,，]/u).map(weekday);
    return { occurrenceDay: (from, direction) => {
      const today = new Date(from * dayLength).getUTCDay();
      const distance = days.reduce((nearest, day) => Math.min(nearest, (direction * (day - today) + 7) % 7), 7);
      return from + direction * distance;
    } };
  }
  if ((match = /^每月(\d{1,2})日$/u.exec(when))) {
    const date = Number(match[1]);
    if (date < 1 || date > 31) return "没有这一天";
    return { occurrenceDay: calendarDay(first => first + date - 1) };
  }
  if ((match = /^每年(\d{1,2})月(\d{1,2})日$/u.exec(when))) {
    const [month, date] = [Number(match[1]), Number(match[2])];
    if (!validDate(2028, month, date)) return "没有这一天";
    return { occurrenceDay: calendarDay(first => first + date - 1, month) };
  }
  if ((match = /^每年(\d{1,2})月第([1-5一二三四五])个周([一二三四五六日天])$/u.exec(when))) {
    const [month, nth, target] = [Number(match[1]), chineseNumber(match[2]!), weekday(match[3]!)];
    if (month < 1 || month > 12) return "没有这个月";
    return { occurrenceDay: calendarDay(first => first + (target - new Date(first * dayLength).getUTCDay() + 7) % 7 + 7 * (nth - 1), month) };
  }
  if ((match = /^每年农历(正|冬|腊|十[一二]|[一二三四五六七八九十]|\d{1,2})月(初[一二三四五六七八九十]|十[一二三四五六七八九]?|二十|廿[一二三四五六七八九]|三十|\d{1,2})日?$/u.exec(when))) {
    const month = lunarMonths[match[1]!] ?? chineseNumber(match[1]!);
    const date = chineseNumber(match[2]!);
    if (!(month >= 1 && month <= 12) || !(date >= 1 && date <= 30)) return "没有这个农历日子";
    // A leap month repeats the month's name but is not that month; a 30th in a short month falls on its last day.
    return { occurrenceDay: dated(lunarDates(month, date)) };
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
    return {
      occurrenceDay: (from, direction) => {
        const day = direction === 1 ? Math.max(from, start) : Math.min(from, end ?? from);
        return day >= start && (end === undefined || day <= end) ? day : undefined;
      },
      ...end === undefined ? { once: true } : {},
      words: (clock, now) => `${since(start, now)}每天 ${clock}${end === undefined ? "" : `，到 ${dateWords(dayOf(end), now)}`}`,
    };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})起每(\d+)天$/u.exec(when))) {
    const [year, month, date, step] = [Number(match[1]), Number(match[2]), Number(match[3]), Number(match[4])];
    if (!validDate(year, month, date)) return "没有这一天";
    if (step < 1) return "间隔天数必须大于 0";
    const start = serialOf(year, month, date);
    return {
      occurrenceDay: (from, direction) => {
        const n = (from - start) / step;
        const multiple = direction === 1 ? Math.max(1, Math.ceil(n)) : Math.floor(n);
        return multiple >= 1 ? start + multiple * step : undefined;
      },
      render: (text, day) => text.replace(/\{天数\}/gu, String(day.serial - start)),
      words: (clock, now) => `${since(start, now)}每 ${step} 天 ${clock}`,
    };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})起每年$/u.exec(when))) {
    const [year, month, date] = [Number(match[1]), Number(match[2]), Number(match[3])];
    if (!validDate(year, month, date)) return "没有这一天";
    return {
      occurrenceDay: calendarDay(first => first + date - 1, month, year + 1),
      render: (text, day) => text.replace(/\{周年\}/gu, String(day.year - year)),
      // The first year only counts the anniversaries, which the text says.
      words: clock => `每年 ${month} 月 ${date} 日 ${clock}`,
    };
  }
  if ((match = /^(\d{4})-(\d{2})-(\d{2})(?:前(\d+(?:[、,，]\d+)*)天)?$/u.exec(when))) {
    const [year, month, date] = [Number(match[1]), Number(match[2]), Number(match[3])];
    if (!validDate(year, month, date)) return "没有这一天";
    const target = serialOf(year, month, date);
    const before = match[4]?.split(/[、,，]/u);
    const dates = [...new Set((before ?? ["0"]).map(days => target - Number(days)))].sort((a, b) => a - b);
    const day = dayOf(target);
    return {
      occurrenceDay: dated(dates),
      once: true,
      render: (text, day) => text.replace(/\{剩余天数\}/gu, String(target - day.serial)),
      words: (clock, now) => before ? `${dateWords(day, now)}前 ${before.join("、")} 天 ${clock}`
        : `${dateWords(day, now)} 周${weekdays[day.weekday]} ${clock}`,
    };
  }
  return "看不懂这个时间";
}

// A 看 job's time: "每 5 分钟", "每 2 小时，至 2026-12-26 18:00". Its times count from Beijing midnight; a day alone ends with it.
function interval(when: string): Pick<Job, "occurrence" | "words"> | string {
  const match = /^每(\d{1,2})(分钟|小时)(?:[,，]?至(\d{4})-(\d{2})-(\d{2})(?:(\d{1,2})[:：](\d{2}))?)?$/u.exec(when);
  if (!match) return "的「看」要写成「每 5 分钟」或「每 2 小时，至 2026-12-26」";
  const count = Number(match[1]), step = count * (match[2] === "分钟" ? 60_000 : 3600_000);
  if (count < 1 || step > dayLength) return "间隔要在 1 分钟到 24 小时之间";
  let end = Infinity;
  const [year, month, date, hour, minute] = match.slice(3).map(Number);
  if (match[3]) {
    if (!validDate(year!, month!, date!) || match[6] && (hour! > 23 || minute! > 59)) return "结束时间无效";
    end = serialOf(year!, month!, date!) * dayLength - offset + (match[6] ? (hour! * 60 + minute!) * 60_000 : dayLength - 1);
  }
  return {
    occurrence: (boundary, direction) => {
      const index = Math.floor((Math.min(boundary, end) + offset) / step) + (direction === 1 ? 1 : 0);
      const time = index * step - offset;
      return time <= end ? time : undefined;
    },
    words: now => `每 ${count} ${match[2]}${match[3] ? `，到 ${dateWords(dayAt(midnightOf(end)), now)}${match[6] ? ` ${match[6].padStart(2, "0")}:${match[7]}` : ""}` : ""}`,
  };
}

// A 看 job names a script of the workspace and its arguments, never a shell command: the note syncs from other devices, and a
// line in it must not run whatever it says.
export function watchedScript(text: string) {
  const [path = "", ...args] = text.split(/\s+/u);
  return /^[^/\\]+(?:\/[^/\\]+)*\.(?:ts|mjs|js)$/u.test(path) && !path.split("/").some(name => name.startsWith(".")) ? { path, args } : undefined;
}

// Reads the schedule note. Every top-level list item must be a job; anything else in the note is prose and is ignored.
export function parseSchedule(text: string) {
  const jobs: Job[] = [];
  const errors: string[] = [];
  for (const [index, line] of text.split("\n").entries()) {
    if (!/^[-*]\s/u.test(line)) continue;
    const item = /^[-*]\s+(（停）|\(停\))?\s*(.+?)\s*[·・]\s*(发|做|看)\s*(?:「\s*([^」]*?)\s*」)?\s*[:：]\s*(.+?)\s*$/u.exec(line);
    const fail = (reason: string) => errors.push(`第 ${index + 1} 行${reason}：${line.trim()}`);
    if (!item) {
      fail("不是「时间 · 发：内容」「时间 · 做：内容」或「间隔 · 看「短名字」：脚本」的格式（发或做后面也可以带「短名字」）");
      continue;
    }
    const [, paused, rawWhen, action, label = "", body] = item;
    // A name of an emoji alone is still a name.
    const rest = label.replace(leadingEmoji, ""), name = rest || label, emoji = label.slice(0, label.length - rest.length).trim();
    const shared = { line: index + 1, when: rawWhen!.trim(), action: action as Job["action"], ...(name ? { name } : {}), ...(emoji ? { emoji } : {}), text: body!, paused: Boolean(paused) };
    if (action === "看") {
      const parsed = interval(rawWhen!.replace(/\s+/gu, ""));
      const problem = typeof parsed === "string" ? parsed : !name ? "的「看」缺少「短名字」"
        : !watchedScript(body!) ? "的「看」只能写笔记目录里的一个脚本（.ts、.mjs 或 .js）和它的参数" : undefined;
      if (problem) fail(problem);
      else jobs.push({ key: digest(`看：${body}`), ...shared, ...parsed as Exclude<typeof parsed, string> });
      continue;
    }
    // The clock is read before spaces are dropped, so "2026-12-01 8:10" cannot run the date into the hour.
    const time = /^(.*?)\s*(\d{1,2})[:：](\d{2})$/u.exec(rawWhen!.trim());
    const hour = Number(time?.[2]), minute = Number(time?.[3]);
    if (!time || hour > 23 || minute > 59) {
      fail(/^每\s*\d+\s*(?:分钟|小时)/u.test(rawWhen!) ? "按分钟或小时重复的只能是「看」" : "缺少时间（如 08:00）");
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
      ...shared,
      occurrence: daily(hour * 60 + minute, parsedRule.occurrenceDay),
      ...(parsedRule.once ? { once: true } : {}),
      ...(parsedRule.render ? { render: parsedRule.render } : {}),
      ...(parsedRule.words ? { words: (now: number) => parsedRule.words!(`${String(hour).padStart(2, "0")}:${time[3]}`, now) } : {}),
    });
  }
  return { jobs, errors };
}

// Convert the exclusive next / inclusive previous instant to the first eligible Beijing date.
function daily(minute: number, occurrenceDay: OccurrenceDay): Occurrence {
  const clock = minute * 60_000 - offset;
  return (boundary, direction) => {
    const from = Math.floor((boundary - clock) / dayLength) + (direction === 1 ? 1 : 0);
    const day = occurrenceDay(from, direction);
    if (day === undefined) return;
    const time = day * dayLength + clock;
    return Number.isFinite(new Date(time).getTime()) ? time : undefined;
  };
}

export function latest(job: Job, after: number, until: number) {
  const time = job.occurrence(until, -1);
  return time !== undefined && time > after ? time : undefined;
}

export function next(job: Job, after: number) {
  return job.occurrence(after, 1);
}

export const sameDay = (time: number | undefined, now: number) => time !== undefined && midnightOf(time) === midnightOf(now);

// A time Max ticked off, when he did, and whether it came while ticked and so was not said.
export type Done = { due: number; at: number; held?: true };

// The time of a job that stands on the list of what comes next: today's, over or not, else the one after it. One he ticked
// stays, ticked, for the rest of that day; then the next takes its place, and a job about one thing has none.
export function standing(job: Job, done: readonly Done[], now: number) {
  const today = done.findLast(({ at }) => sameDay(at, now));
  if (today) return { due: today.due, done: true };
  const due = undone(job, done, midnightOf(now) - 1);
  return due === undefined ? undefined : { due, done: false };
}

// The next time after `after` that Max has not ticked off.
export function undone(job: Job, done: readonly Done[], after: number) {
  if (job.once && done.length) return;
  let due = next(job, after);
  while (due !== undefined && done.some(done => done.due === due)) due = next(job, due);
  return due;
}

// A time as Max reads it: "12 月 5 日 周六 08:00", with the year when it is not this year.
export function when(time: number, now = Date.now()) {
  const day = dayAt(midnightOf(time));
  return `${dateWords(day, now)} 周${weekdays[day.weekday]} ${new Date(time + offset).toISOString().slice(11, 16)}`;
}

// A job as the apps show it: its time in Max's words, and its text as the next message will read it (the last one, once
// none is left to come), placeholders filled in. A date and a list of days each stay whole on a line ("6 月 27 日",
// "前 30、7、1 天"), so a long rule wraps between phrases.
export function shown(job: Job, now: number) {
  const at = next(job, now) ?? latest(job, -Infinity, now);
  return {
    when: (job.words?.(now) ?? job.when).replace(/(?<=[\d年月日前]) (?=[\d年月日天个])/gu, "\u00a0").replace(/(?<=\d、)(?=\d)/gu, "\u2060"),
    text: at === undefined ? job.text : jobText(job, at),
  };
}
