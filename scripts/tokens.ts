// Writes design/tokens.json as Swift and Kotlin constants, so no platform types a colour, a size or a duration by hand,
// and design/icons as the drawings Icon draws. Run after changing either: node scripts/tokens.ts
import { readFileSync, writeFileSync } from "node:fs";
import { readIcons } from "./icons.ts";

type Tokens = {
  color: Record<string, { light: string; dark: string; opacity?: number }>;
  size: Record<string, number>;
  motion: Record<string, number>;
};

const root = new URL("..", import.meta.url).pathname;
const tokens: Tokens = JSON.parse(readFileSync(root + "design/tokens.json", "utf8"));
const note = "Generated from design/tokens.json by scripts/tokens.ts. Do not edit.";
// A colour drawn see-through, such as ink at 60%, as the alpha byte Compose takes in front of its hex.
const alpha = (opacity = 1) => Math.round(opacity * 255).toString(16).toUpperCase().padStart(2, "0");
const lines = <T>(group: Record<string, T>, line: (name: string, value: T) => string) =>
  Object.entries(group).map(([name, value]) => "    " + line(name, value)).join("\n");

writeFileSync(root + "packages/apple-client/Sources/DouKit/UI/Tokens.swift", `// ${note}
import SwiftUI

public enum Tokens {
${lines(tokens.color, (name, c) => `public static let ${name} = Color(light: 0x${c.light}, dark: 0x${c.dark})${c.opacity ? `.opacity(${c.opacity})` : ""}`)}

${lines(tokens.size, (name, value) => `public static let ${name}: CGFloat = ${value}`)}

    public enum Duration {
${lines(tokens.motion, (name, value) => `    public static let ${name}: Double = ${value}`)}
    }
}

// So a view says .foregroundStyle(.inkSoft) as it says .secondary.
public extension ShapeStyle where Self == Color {
${lines(tokens.color, name => `static var ${name}: Color { Tokens.${name} }`)}
}
`);

const icons = readIcons(root + "design/icons");
writeFileSync(root + "packages/apple-client/Sources/DouKit/UI/IconDrawings.swift", `// Generated from design/icons by scripts/tokens.ts. Do not edit.
extension Icon {
    public enum Kind: Sendable, CaseIterable {
        case ${Object.keys(icons).join(", ")}
    }

    static let drawings: [Kind: Drawing] = [
${Object.entries(icons).map(([name, d]) => `        .${name}: Drawing(body: "${d.body}", cut: "${d.cut}", line: "${d.line}"),`).join("\n")}
    ]
}
`);

writeFileSync(root + "clients/android/app/src/main/java/com/max1874/dou/Tokens.kt", `// ${note}
package com.max1874.dou

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

object Tokens {
    class Pair(val light: Color, val dark: Color)

${lines(tokens.color, (name, c) => `val ${name} = Pair(Color(0x${alpha(c.opacity)}${c.light}), Color(0x${alpha(c.opacity)}${c.dark}))`)}

${lines(tokens.size, (name, value) => `val ${name} = ${value}.dp`)}

    object Duration {
${lines(tokens.motion, (name, value) => `    const val ${name} = ${Math.round(value * 1000)}`)}
    }
}
`);
