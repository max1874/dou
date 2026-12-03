// Reads Dou's icons from design/icons/*.svg: stroked centre lines on a 16-unit grid, each element a body (filled in
// the filled form), a cut (knocked out of the filled form) or, unmarked, a line. Every shape comes out as absolute
// M, L, C and Z, the one path language each platform reads without a library.
import { readFileSync, readdirSync } from "node:fs";

export type Drawing = { body: string; cut: string; line: string };

const k = 0.5522847498; // a quarter circle's cubic handle
const n = (v: number) => String(Math.round(v * 1000) / 1000);

export function readIcons(dir: string): Record<string, Drawing> {
  const icons: Record<string, Drawing> = {};
  for (const file of readdirSync(dir).filter(f => f.endsWith(".svg")).sort()) {
    const name = file.slice(0, -4);
    const drawing: Drawing = { body: "", cut: "", line: "" };
    const svg = readFileSync(`${dir}/${file}`, "utf8");
    if (!svg.includes('viewBox="0 0 16 16"')) throw new Error(`${file}: not on the 16-unit grid`);
    for (const [, tag, attrs] of svg.matchAll(/<(\w+)\s([^>]*?)\/>/g)) {
      const a = Object.fromEntries([...attrs.matchAll(/([\w-]+)="([^"]*)"/g)].map(([, key, value]) => [key, value]));
      const role = (a.class ?? "line") as keyof Drawing;
      if (!(role in drawing)) throw new Error(`${file}: unknown class ${a.class}`);
      drawing[role] += (drawing[role] ? " " : "") + shape(tag, a, file);
    }
    icons[name] = drawing;
  }
  return icons;
}

function shape(tag: string, a: Record<string, string>, file: string): string {
  const f = (key: string) => Number(a[key] ?? 0);
  switch (tag) {
    case "path": return path(a.d, file);
    case "circle": return ellipse(f("cx"), f("cy"), f("r"), f("r"));
    case "ellipse": return ellipse(f("cx"), f("cy"), f("rx"), f("ry"));
    case "rect": return rect(f("x"), f("y"), f("width"), f("height"), f("rx"));
    default: throw new Error(`${file}: <${tag}> is not drawn`);
  }
}

function ellipse(cx: number, cy: number, rx: number, ry: number): string {
  const [x, y] = [rx * k, ry * k];
  return [`M ${n(cx + rx)} ${n(cy)}`,
    `C ${n(cx + rx)} ${n(cy + y)} ${n(cx + x)} ${n(cy + ry)} ${n(cx)} ${n(cy + ry)}`,
    `C ${n(cx - x)} ${n(cy + ry)} ${n(cx - rx)} ${n(cy + y)} ${n(cx - rx)} ${n(cy)}`,
    `C ${n(cx - rx)} ${n(cy - y)} ${n(cx - x)} ${n(cy - ry)} ${n(cx)} ${n(cy - ry)}`,
    `C ${n(cx + x)} ${n(cy - ry)} ${n(cx + rx)} ${n(cy - y)} ${n(cx + rx)} ${n(cy)} Z`].join(" ");
}

function rect(x: number, y: number, w: number, h: number, r: number): string {
  const c = r * (1 - k);
  return [`M ${n(x + r)} ${n(y)} L ${n(x + w - r)} ${n(y)}`,
    `C ${n(x + w - c)} ${n(y)} ${n(x + w)} ${n(y + c)} ${n(x + w)} ${n(y + r)} L ${n(x + w)} ${n(y + h - r)}`,
    `C ${n(x + w)} ${n(y + h - c)} ${n(x + w - c)} ${n(y + h)} ${n(x + w - r)} ${n(y + h)} L ${n(x + r)} ${n(y + h)}`,
    `C ${n(x + c)} ${n(y + h)} ${n(x)} ${n(y + h - c)} ${n(x)} ${n(y + h - r)} L ${n(x)} ${n(y + r)}`,
    `C ${n(x)} ${n(y + c)} ${n(x + c)} ${n(y)} ${n(x + r)} ${n(y)} Z`].join(" ");
}

/** An SVG path in M, L, H, V, Q, C, A and Z (absolute or relative), as absolute M, L, C and Z. */
function path(d: string, file: string): string {
  const tokens = d.match(/[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?/g) ?? [];
  const out: string[] = [];
  let [x, y, sx, sy, i] = [0, 0, 0, 0, 0];
  let command = "";
  const num = () => Number(tokens[i++]);
  while (i < tokens.length) {
    if (/[a-zA-Z]/.test(tokens[i])) command = tokens[i++];
    const rel = command === command.toLowerCase();
    const [dx, dy] = rel ? [x, y] : [0, 0];
    switch (command.toUpperCase()) {
      case "M": [x, y] = [num() + dx, num() + dy]; [sx, sy] = [x, y]; out.push(`M ${n(x)} ${n(y)}`); command = rel ? "l" : "L"; break;
      case "L": [x, y] = [num() + dx, num() + dy]; out.push(`L ${n(x)} ${n(y)}`); break;
      case "H": x = num() + dx; out.push(`L ${n(x)} ${n(y)}`); break;
      case "V": y = num() + dy; out.push(`L ${n(x)} ${n(y)}`); break;
      case "C": { const p = [num() + dx, num() + dy, num() + dx, num() + dy, num() + dx, num() + dy];
        [x, y] = [p[4], p[5]]; out.push(`C ${p.map(n).join(" ")}`); break; }
      case "Q": { const [qx, qy, ex, ey] = [num() + dx, num() + dy, num() + dx, num() + dy];
        out.push(`C ${n(x + (qx - x) * 2 / 3)} ${n(y + (qy - y) * 2 / 3)} ${n(ex + (qx - ex) * 2 / 3)} ${n(ey + (qy - ey) * 2 / 3)} ${n(ex)} ${n(ey)}`);
        [x, y] = [ex, ey]; break; }
      case "A": { const [rx, ry, rot, large, sweep, ex, ey] = [num(), num(), num(), num(), num(), num() + dx, num() + dy];
        if (rot !== 0 || rx !== ry) throw new Error(`${file}: only circular arcs are drawn`);
        out.push(...arc(x, y, rx, large === 1, sweep === 1, ex, ey)); [x, y] = [ex, ey]; break; }
      case "Z": [x, y] = [sx, sy]; out.push("Z"); break;
      default: throw new Error(`${file}: path command ${command} is not drawn`);
    }
  }
  return out.join(" ");
}

/** A circular SVG arc from its end points to cubics, a quarter turn or less each. */
function arc(x1: number, y1: number, r: number, large: boolean, sweep: boolean, x2: number, y2: number): string[] {
  const [mx, my] = [(x2 - x1) / 2, (y2 - y1) / 2];
  const half = Math.hypot(mx, my);
  r = Math.max(r, half);
  const offset = Math.sqrt(Math.max(0, r * r - half * half)) * (large === sweep ? -1 : 1);
  const [cx, cy] = [x1 + mx - (offset * my) / half, y1 + my + (offset * mx) / half];
  const start = Math.atan2(y1 - cy, x1 - cx);
  let turn = Math.atan2(y2 - cy, x2 - cx) - start;
  if (sweep && turn < 0) turn += 2 * Math.PI;
  if (!sweep && turn > 0) turn -= 2 * Math.PI;
  const parts = Math.ceil(Math.abs(turn) / (Math.PI / 2) - 1e-9);
  const step = turn / parts, h = (4 / 3) * Math.tan(step / 4) * r;
  const out: string[] = [];
  for (let p = 0; p < parts; p++) {
    const [a, b] = [start + p * step, start + (p + 1) * step];
    out.push(`C ${n(cx + r * Math.cos(a) - h * Math.sin(a))} ${n(cy + r * Math.sin(a) + h * Math.cos(a))} ` +
      `${n(cx + r * Math.cos(b) + h * Math.sin(b))} ${n(cy + r * Math.sin(b) - h * Math.cos(b))} ${n(cx + r * Math.cos(b))} ${n(cy + r * Math.sin(b))}`);
  }
  return out;
}
