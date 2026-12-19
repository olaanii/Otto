import { readdirSync, readFileSync, writeFileSync } from "node:fs";
const list = [
  ".gitignore",
  "package.json",
  "tsconfig.json",
  "opaque.json",
  "captions.json",
  ...["scripts", "src", "public"].flatMap((d) =>
    readdirSync(d, { recursive: true, withFileTypes: true })
      .filter((f) => f.isFile())
      .map((f) => (f.parentPath + "/" + f.name).replaceAll("\\", "/")),
  ),
];
const read = (f) => readFileSync(f, "utf8");
const code = list.filter((f) => !f.endsWith(".wav"));
writeFileSync(
  "PROJECT.md",
  [
    "# Otto launch film",
    "The working diff breaks into slices. Cyan traces each dependency as the stack settles. The final hold gives the logo and download line room to breathe.",
    "## File tree",
    "```",
    ...list,
    "README.md",
    "bun.lock (generated dependency lockfile)",
    "```",
    ...code.map(
      (f) =>
        "## " + f + "\n\n```" + f.split(".").pop() + "\n" + read(f) + "\n```\n",
    ),
    "## README.md",
    read("README.md"),
  ].join("\n"),
);
