// Writes design/tokens.json as Swift and Kotlin constants, so no platform types a colour, a size or a duration by hand.
// Run after changing the file: node scripts/tokens.ts
import { readFileSync, writeFileSync } from "node:fs";

type Tokens = {
  color: Record<string, { light: string; dark: string }>;
  size: Record<string, number>;
  motion: Record<string, number>;
};

const root = new URL("..", import.meta.url).pathname;
const tokens: Tokens = JSON.parse(readFileSync(root + "design/tokens.json", "utf8"));
const note = "Generated from design/tokens.json by scripts/tokens.ts. Do not edit.";
const lines = <T>(group: Record<string, T>, line: (name: string, value: T) => string) =>
  Object.entries(group).map(([name, value]) => "    " + line(name, value)).join("\n");

writeFileSync(root + "packages/apple-client/Sources/DouKit/UI/Tokens.swift", `// ${note}
import SwiftUI

public enum Tokens {
${lines(tokens.color, (name, c) => `public static let ${name} = Color(light: 0x${c.light}, dark: 0x${c.dark})`)}

${lines(tokens.size, (name, value) => `public static let ${name}: CGFloat = ${value}`)}

    public enum Duration {
${lines(tokens.motion, (name, value) => `    public static let ${name}: Double = ${value}`)}
    }
}
`);

writeFileSync(root + "clients/android/app/src/main/java/com/max1874/dou/Tokens.kt", `// ${note}
package com.max1874.dou

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

object Tokens {
    class Pair(val light: Color, val dark: Color)

${lines(tokens.color, (name, c) => `val ${name} = Pair(Color(0xFF${c.light}), Color(0xFF${c.dark}))`)}

${lines(tokens.size, (name, value) => `val ${name} = ${value}.dp`)}

    object Duration {
${lines(tokens.motion, (name, value) => `    const val ${name} = ${Math.round(value * 1000)}`)}
    }
}
`);
