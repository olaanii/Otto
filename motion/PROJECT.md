# Otto launch film
The working diff breaks into slices. Cyan traces each dependency as the stack settles. The final hold gives the logo and download line room to breathe.
## File tree
```
.gitignore
package.json
tsconfig.json
opaque.json
captions.json
scripts/assets.mjs
scripts/book.mjs
scripts/fallbacks.mjs
scripts/gallery.mjs
scripts/render.mjs
scripts/verify.mjs
src/index.ts
src/Root.tsx
src/story.json
src/theme.ts
src/compositions/Launch.tsx
src/compositions/Onboard.tsx
src/motion/index.ts
src/scenes/Actions.tsx
src/scenes/Brand.tsx
src/scenes/Changes.tsx
src/ui/Kit.tsx
public/bed.wav
public/captions.json
public/Otto.srt
public/otto.svg
public/tick.wav
README.md
bun.lock (generated dependency lockfile)
```
## .gitignore

```gitignore
node_modules/
out/
.cache/


```

## package.json

```json
{
  "name": "otto-motion",
  "version": "1.0.0",
  "private": true,
  "scripts": {
    "studio": "remotion studio",
    "check": "tsc --noEmit",
    "assets": "node scripts/assets.mjs"
  },
  "dependencies": {
    "@remotion/captions": "4.0.544",
    "@remotion/cli": "4.0.544",
    "@remotion/google-fonts": "4.0.544",
    "@remotion/transitions": "4.0.544",
    "lucide-react": "0.468.0",
    "react": "19.2.3",
    "react-dom": "19.2.3",
    "remotion": "4.0.544",
    "zod": "4.6.7"
  },
  "devDependencies": {
    "@types/react": "19.2.7",
    "@types/react-dom": "19.2.3",
    "typescript": "5.9.3",
    "prettier": "3.7.4",
    "ffmpeg-static": "5.2.0"
  }
}

```

## tsconfig.json

```json
{
  "compilerOptions": {
    "strict": true,
    "target": "ES2022",
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "jsx": "react-jsx",
    "resolveJsonModule": true,
    "esModuleInterop": true,
    "skipLibCheck": true,
    "noEmit": true
  },
  "include": [
    "src"
  ]
}

```

## opaque.json

```json
{"transparent":false}

```

## captions.json

```json
{"burnIn":true}

```

## scripts/assets.mjs

```mjs
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
const story = JSON.parse(
  readFileSync(process.argv[2] || "src/story.json", "utf8"),
);
mkdirSync("public", { recursive: true });
const rate = 44100;
function wav(file, seconds, fn) {
  const n = Math.round(seconds * rate),
    buf = Buffer.alloc(44 + n * 2);
  buf.write("RIFF");
  buf.writeUInt32LE(36 + n * 2, 4);
  buf.write("WAVEfmt ", 8);
  buf.writeUInt32LE(16, 16);
  buf.writeUInt16LE(1, 20);
  buf.writeUInt16LE(1, 22);
  buf.writeUInt32LE(rate, 24);
  buf.writeUInt32LE(rate * 2, 28);
  buf.writeUInt16LE(2, 32);
  buf.writeUInt16LE(16, 34);
  buf.write("data", 36);
  buf.writeUInt32LE(n * 2, 40);
  for (let i = 0; i < n; i++)
    buf.writeInt16LE(Math.round(32767 * fn(i / rate)), 44 + 2 * i);
  writeFileSync("public/" + file + ".wav", buf);
}
const sin = (hz, t) => Math.sin(2 * Math.PI * hz * t);
wav(
  "tick",
  0.21,
  (t) =>
    0.21 *
    (1 - Math.exp(-1400 * t)) *
    Math.exp(-42 * t) *
    (sin(880, t) + 0.3 * sin(1318, t) + 0.15 * sin(2640, t)),
);
const length = story.seconds.reduce((a, b) => a + b);
const chords = [
  [146.83, 220, 277.18, 329.63],
  [123.47, 185, 293.66, 369.99],
  [98, 196, 246.94, 329.63],
  [110, 164.81, 246.94, 293.66],
];
wav("bed", length, (t) => {
  let v = 0;
  for (let i = Math.floor(t / 7) - 1; i <= Math.floor(t / 7); i++) {
    const s = t - i * 7;
    chords[(i + 4) % 4].forEach((hz, j) => {
      v +=
        0.036 *
        sin(0.035714, s) ** 2 *
        (sin(hz, t) + 0.35 * sin(hz + 0.23, t) + 0.17 * sin(2 * hz, t));
    });
  }
  return v * Math.min(1, t / 2, (length - t) / 3);
});
const time = (n) => new Date(n).toISOString().slice(11, 23).replace(".", ",");
let ms = 0;
const captions = story.titles.map((text, i) => {
  const startMs = ms + (i === 0 ? 1700 : 400);
  ms += story.seconds[i] * 1000;
  return {
    text: i === 6 ? text + "\n" + story.cta : text,
    startMs,
    endMs: ms - 200,
    timestampMs: null,
    confidence: null,
  };
});
writeFileSync(
  "public/Otto.srt",
  captions
    .map((c, i) =>
      [i + 1, time(c.startMs) + " --> " + time(c.endMs), c.text, ""].join("\n"),
    )
    .join("\n"),
);
writeFileSync("public/captions.json", JSON.stringify(captions, null, 2));

```

## scripts/book.mjs

```mjs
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

```

## scripts/fallbacks.mjs

```mjs
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
const ffmpeg = process.env.FFMPEG_PATH || "ffmpeg";
for (let i = 1; i <= 5; i++) {
  const stem = "out/Onboard0" + i;
  if (!existsSync(stem + ".webm")) throw Error("Missing " + stem + ".webm");
  const result = spawnSync(
    ffmpeg,
    [
      "-y",
      "-v",
      "error",
      "-c:v",
      "libvpx-vp9",
      "-i",
      stem + ".webm",
      "-f",
      "lavfi",
      "-i",
      "color=c=0x141414:s=1280x720:r=30",
      "-filter_complex",
      "[1:v][0:v]overlay=shortest=1:format=auto,format=yuv420p",
      "-c:v",
      "libx264",
      "-crf",
      "16",
      "-movflags",
      "+faststart",
      stem + ".mp4",
    ],
    { stdio: "inherit" },
  );
  if (result.status !== 0)
    throw result.error || Error("Conversion failed for " + stem);
  console.log(stem + ".mp4");
}

```

## scripts/gallery.mjs

```mjs
import { readFileSync, writeFileSync, copyFileSync } from "node:fs";
const srt = readFileSync("public/Otto.srt", "utf8");
copyFileSync("public/Otto.srt", "out/Otto.srt");
const cues = srt
  .trim()
  .split(/\r?\n\r?\n/)
  .map((block) => {
    const [, times, ...lines] = block.split(/\r?\n/);
    const [start, end] = times.split(" --> ").map((s) =>
      s
        .replace(",", ".")
        .split(":")
        .reduce((total, n) => 60 * total + Number(n), 0),
    );
    return [start, end, lines.join("\n")];
  });
const names = [
  "Connect an agent",
  "Atomic commits",
  "Stacked pull requests",
  "Guardrails",
  "Quick HUD",
];
const clips = names.map((name, i) => {
  const id = "Onboard0" + (i + 1);
  return `<article><h3>${name}</h3>
 <video controls muted loop playsinline preload="none" poster="${id}.png">
 <source src="${id}.webm" type="video/webm"><source src="${id}.mp4" type="video/mp4"></video>
 <p><a href="${id}.webm" download>WebM</a> <a href="${id}.mp4" download>MP4</a> <a href="${id}.png" download>Poster</a></p></article>`;
});
writeFileSync(
  "out/index.html",
  `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Otto · Launch film</title>
<style>
*{box-sizing:border-box}body{font:16px system-ui;background:#141414;color:#f6f6f6;margin:0 auto;padding:4vw;max-width:1300px}h1,h2,h3{font-weight:500;letter-spacing:-.035em}h1{font-size:clamp(30px,5vw,68px)}h2{margin-top:72px}a{color:#60cdff;text-decoration:none;margin-right:18px;line-height:2}a:hover{text-decoration:underline}video{width:100%;display:block;border-radius:12px;background:#1b1b1b;aspect-ratio:16/9}section{display:grid;gap:28px;grid-template-columns:repeat(auto-fit,minmax(min(450px,100%),1fr))}article video{background:#242424}p{color:#b1b1b1}
</style><main><h1>Your agent writes. Otto organizes.</h1>
<video id="film" controls playsinline preload="metadata" src="OttoLaunch.mp4" poster="OttoLaunch-345.png"></video>
<p><a href="OttoLaunch.mp4" download>1080p</a><a href="OttoLaunch4K.mp4" download>4K</a><a href="OttoVertical.mp4">Vertical</a><a href="Otto.srt" download>Captions</a></p>
<h2>Onboarding</h2><section>${clips.join("")}</section></main>
<script>
const film=document.querySelector('#film');
const track=film.addTextTrack("captions","English","en");
track.mode="hidden";
for(const cue of ${JSON.stringify(cues).replaceAll("<", "\\u003c")})track.addCue(new VTTCue(...cue));
const reduced=matchMedia("(prefers-reduced-motion: reduce)");
function sync(){for(const v of document.querySelectorAll('article video')){
 if(reduced.matches){v.pause();v.load();v.loop=false}
 else {v.loop=true;v.play().catch(()=>{})}
}}
reduced.addEventListener("change",sync);sync();
</script></html>`,
);

```

## scripts/render.mjs

```mjs
import { bundle } from "@remotion/bundler";
import {
  openBrowser,
  selectComposition,
  renderMedia,
  renderStill,
} from "@remotion/renderer";
import { existsSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";

mkdirSync("out", { recursive: true });
const serveUrl =
  process.env.OTTO_BUNDLE ||
  (await bundle({ entryPoint: resolve("src/index.ts") }));
console.log(serveUrl);
const browser = await openBrowser("chrome");
const loops = Array.from({ length: 5 }, (_, i) => "Onboard0" + (i + 1));
const films = ["OttoLaunch", "OttoVertical", "OttoLaunch4K"];
const targets = process.argv.slice(2);
const wants = (name) => !targets.length || targets.includes(name);
try {
  for (const id of wants("stills") ? [...loops, ...films] : []) {
    const options = {
      serveUrl,
      puppeteerInstance: browser,
      timeoutInMilliseconds: 120000,
    };
    const composition = await selectComposition({ ...options, id });
    const loop = loops.includes(id);
    const output = "out/" + id;
    if (targets.length <= 1 || targets.includes(id)) {
      for (const frame of loop
        ? [170]
        : [100, 345, 510, 665, 955, 1190, 1390, 1460, 1680]) {
        await renderStill({
          ...options,
          composition,
          frame,
          output: output + (loop ? "" : "-" + frame) + ".png",
          imageFormat: "png",
        });
        console.log(id, frame);
      }
    }
  }
  for (const id of [...loops, ...films]) {
    if (!wants(id)) continue;
    const options = {
      serveUrl,
      puppeteerInstance: browser,
      timeoutInMilliseconds: 120000,
    };
    const composition = await selectComposition({ ...options, id });
    const loop = loops.includes(id);
    const output = "out/" + id + (loop ? ".webm" : ".mp4");
    if (existsSync(output)) continue;
    const start = Date.now();
    let last = -1;
    await renderMedia({
      ...options,
      composition,
      outputLocation: output,
      concurrency: 3,
      ...(loop
        ? { codec: "vp9", pixelFormat: "yuva420p", imageFormat: "png", crf: 20 }
        : { codec: "h264", crf: 16, jpegQuality: 95 }),
      onProgress: ({ progress }) => {
        const pct = Math.floor(progress * 10);
        if (pct > last) {
          last = pct;
          console.log(
            id,
            pct * 10 + "%",
            Math.round((Date.now() - start) / 1000) + "s",
          );
        }
      },
    });
  }
} finally {
  await browser.close({ silent: true });
}

```

## scripts/verify.mjs

```mjs
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import assert from "node:assert/strict";
const ff = process.env.FFMPEG_PATH || "ffmpeg";
const probe = process.env.FFPROBE_PATH || "ffprobe";
const records = [];
const names = Array.from({ length: 5 }, (_, i) => "Onboard0" + (i + 1));
const files = [
  ...names.flatMap((id) => [id + ".webm", id + ".mp4"]),
  "OttoLaunch.mp4",
  "OttoVertical.mp4",
  "OttoLaunch4K.mp4",
];
for (const file of files) {
  if (process.argv.length > 2 && !process.argv.slice(2).includes(file))
    continue;
  const path = "out/" + file;
  const info = JSON.parse(
    execFileSync(probe, [
      "-v",
      "error",
      "-show_streams",
      "-show_format",
      "-of",
      "json",
      path,
    ]),
  );
  const video = info.streams.find((stream) => stream.codec_type === "video");
  const loop = file.startsWith("Onboard"),
    alpha = file.endsWith(".webm");
  const dimensions = loop
    ? [1280, 720]
    : file.includes("Vertical")
      ? [1080, 1920]
      : file.includes("4K")
        ? [3840, 2160]
        : [1920, 1080];
  assert.deepEqual([video.width, video.height], dimensions);
  assert.equal(video.r_frame_rate, "30/1");
  assert.equal(video.codec_name, alpha ? "vp9" : "h264");
  assert(Math.abs(Number(info.format.duration) - (loop ? 7 : 58)) < 0.08);
  const sound = info.streams.some((s) => s.codec_type === "audio");
  assert.equal(sound, !loop);
  const check = {
    file,
    dimensions,
    fps: 30,
    seconds: Number(info.format.duration),
    sound,
  };
  if (alpha) {
    const buf = execFileSync(ff, [
      "-v",
      "error",
      "-c:v",
      "libvpx-vp9",
      "-i",
      path,
      "-vf",
      "select=eq(n\\,0)+eq(n\\,209),scale=320:180",
      "-vsync",
      "0",
      "-pix_fmt",
      "rgba",
      "-f",
      "rawvideo",
      "-",
    ]);
    const bytes = 320 * 180 * 4;
    assert.equal(buf.length, bytes * 2);
    assert(buf[3] < 5 && buf[(90 * 320 + 160) * 4 + 3] > 245);
    check.alpha = true;
    let error = 0;
    for (let i = 0; i < bytes; i++) error += Math.abs(buf[i] - buf[i + bytes]);
    check.seamMeanAbsoluteError = error / bytes;
    assert(check.seamMeanAbsoluteError < 4);
  }
  console.log(check);
  records.push(check);
}
if (records.length === files.length)
  writeFileSync("out/verification.json", JSON.stringify(records, null, 2));

```

## src/index.ts

```ts
import { registerRoot } from "remotion";
import { Root } from "./Root";
registerRoot(Root);

```

## src/Root.tsx

```tsx
import { Composition } from "remotion";
import { launch, onboard, clips, defaults, type Loop } from "./theme";
import { Launch } from "./compositions/Launch";
import { Onboard } from "./compositions/Onboard";
import { sum } from "./motion";

const crops = Array.from(
  { length: 5 },
  (_, index) =>
    function Clip(settings: Loop) {
      return <Onboard settings={settings} index={index} />;
    },
);
export const Root = () => (
  <>
    {(
      [
        ["OttoLaunch", 1920, 1080],
        ["OttoLaunch4K", 3840, 2160],
        ["OttoVertical", 1080, 1920],
      ] as const
    ).map(([id, width, height]) => (
      <Composition
        key={id}
        id={id}
        component={Launch}
        schema={launch}
        defaultProps={defaults}
        fps={30}
        width={width}
        height={height}
        calculateMetadata={({ props }) => ({
          durationInFrames: sum(launch.parse(props).seconds) * 30,
        })}
      />
    ))}
    {crops.map((component, i) => (
      <Composition
        key={i}
        id={"Onboard0" + (i + 1)}
        component={component}
        schema={onboard}
        defaultProps={clips}
        fps={30}
        width={1280}
        height={720}
        calculateMetadata={({ props }) => ({
          durationInFrames: onboard.parse(props).duration * 30,
        })}
      />
    ))}
  </>
);

```

## src/story.json

```json
{
  "colors": {
    "window": "#202020",
    "panel": "#2b2b2b",
    "card": "#2f2f2f",
    "line": "#3a3a3a",
    "ground": "#141414",
    "light": "#1b1b1b",
    "accent": "#60cdff",
    "success": "#6ccb5f",
    "warning": "#fce100",
    "error": "#ff99a4",
    "add": "#1f3a2a",
    "remove": "#3d2226",
    "ink": "#f6f6f6",
    "muted": "#b1b1b1"
  },
  "titles": [
    "Your agent writes.",
    "Otto slices it into atomic commits.",
    "Stacked PRs that stay in order.",
    "Safe by default.",
    "Bring the subscriptions you already have.",
    "Ctrl + Shift + K",
    "Your agent writes. Otto organizes."
  ],
  "cta": "Download for Windows, macOS and Linux",
  "agents": ["Antigravity", "Claude Code", "Cursor", "Codex", "Copilot"],
  "commits": [
    "feat: add session store",
    "fix: refresh expired tokens",
    "test: cover token refresh",
    "docs: explain sessions"
  ],
  "labels": {
    "connected": "Connected",
    "signIn": "Sign in",
    "detected": "CLI detected",
    "blocked": "Blocked before staging",
    "price": "$0 extra token fees",
    "command": "Push Stack to GitHub",
    "updated": "Stack updated",
    "limits": "Slicing rules",
    "changes": "Working changes",
    "canvas": "Rebase canvas",
    "message": "Commit message"
  },
  "seconds": [5, 9, 10, 9, 9, 8, 8],
  "burnIn": false,
  "audio": true
}

```

## src/theme.ts

```ts
import { loadFont as inter } from "@remotion/google-fonts/Inter";
import { loadFont as jet } from "@remotion/google-fonts/JetBrainsMono";
import { z } from "zod";
import story from "./story.json";
export const sans = inter("normal", {
  weights: ["400", "500", "600"],
  subsets: ["latin"],
}).fontFamily;
export const mono = jet("normal", {
  weights: ["400"],
  subsets: ["latin"],
}).fontFamily;
function fields<T extends Record<string, string>>(o: T, field: z.ZodString) {
  return z.object(
    Object.fromEntries(Object.keys(o).map((k) => [k, field])) as {
      [K in keyof T]: z.ZodString;
    },
  );
}
const words = z.string().min(1);
const common = z.object({
  colors: fields(story.colors, z.string().regex(/^#[0-9a-f]{6}$/i)),
  labels: fields(story.labels, words),
  commits: z.array(words).length(4),
  agents: z.array(words).length(5),
});
export const launch = common.extend({
  titles: z.array(words).length(7),
  cta: words,
  seconds: z.array(z.number().int().min(4).max(15)).length(7),
  audio: z.boolean(),
  burnIn: z.boolean(),
});
export const onboard = common.extend({
  duration: z.number().int().min(6).max(8),
  transparent: z.boolean(),
});
export type Design = z.infer<typeof common>;
export type Film = z.infer<typeof launch>;
export type Loop = z.infer<typeof onboard>;
export type Shot = Design & { f: number };
export const defaults = launch.parse(story);
export const clips = onboard.parse({
  ...story,
  duration: 7,
  transparent: true,
});

```

## src/compositions/Launch.tsx

```tsx
import {
  AbsoluteFill,
  Audio,
  Sequence,
  Series,
  staticFile,
  useCurrentFrame,
  useVideoConfig,
} from "remotion";
import type { Caption } from "@remotion/captions";
import { TransitionSeries, linearTiming } from "@remotion/transitions";
import { fade } from "@remotion/transitions/fade";
import { sans, type Film } from "../theme";
import { sum, reveal, ramp } from "../motion";
import { center, Diff, Window, logo, abs } from "../ui/Kit";
import { Slice, Stack } from "../scenes/Changes";
import { Guard, Hud } from "../scenes/Actions";
import { Agents } from "../scenes/Brand";

const hits = [
  [],
  [58, 65, 72, 79],
  [44, 50, 56, 62, 92, 125],
  [78, 144],
  [102],
  [30, 97, 135],
  [],
];
function Scene({ story: s, index: i }: { story: Film; index: number }) {
  const frame = useCurrentFrame(),
    { width, height } = useVideoConfig();
  const tall = width < height,
    seconds = s.seconds[i],
    t = frame / (seconds * 30);
  const f = t * 180,
    c = s.colors,
    props = { ...s, f };
  const size = tall ? 1080 : 1920;
  const scale = 1 + 0.052 * Math.min(1, t);
  const fontSize = tall ? 74 : Math.min(82, 2850 / s.titles[i].length);
  const title = (
    <div
      style={{
        ...reveal(frame, i === 0 ? 50 : 8),
        fontWeight: 500,
        fontSize,
        lineHeight: 1.13,
        letterSpacing: "-0.048em",
        textAlign: "center",
        maxWidth: size * 0.89,
        textWrap: "balance",
      }}
    >
      {s.titles[i]}
    </div>
  );
  const panel =
    i === 1 ? (
      <Slice {...props} />
    ) : i === 2 ? (
      <Stack {...props} />
    ) : i === 3 ? (
      <Guard {...props} />
    ) : (
      <Hud {...props} />
    );
  return (
    <AbsoluteFill
      style={{
        ...center,
        background:
          "radial-gradient(ellipse at 50% 42%," +
          c.light +
          "," +
          c.ground +
          " 78%)",
      }}
    >
      {i === 0 ? (
        <>
          <div
            style={{
              ...abs(0, -115),
              width: size,
              opacity: 1 - 0.85 * ramp(frame, 36, 32),
              transform:
                "translateY(" + -250 * t + "px) scale(" + 1.16 * scale + ")",
            }}
          >
            <Diff colors={c} count={tall ? 64 : 44} />
          </div>
          <div
            style={{
              ...abs(0, 0),
              width: size,
              height: "100%",
              background:
                "linear-gradient(90deg, transparent, #14141455 75%),linear-gradient(0deg,#141414,transparent 25%,transparent 75%,#141414)",
            }}
          />
          <div
            style={{
              transform: "scale(" + 1.27 * scale + ")",
              maxWidth: "74%",
            }}
          >
            {!s.burnIn && title}
          </div>
        </>
      ) : i === 6 ? (
        <div
          style={{
            ...center,
            flexDirection: "column",
            gap: 65,
            transform: "scale(" + scale + ")",
            width: "100%",
          }}
        >
          <div
            style={{
              ...center,
              ...reveal(frame, 6),
              fontSize: 148,
              fontWeight: 600,
              letterSpacing: "-0.065em",
              gap: 32,
            }}
          >
            {logo(158)}Otto
          </div>
          {!s.burnIn && (
            <>
              <div
                style={{
                  ...reveal(frame, 33),
                  fontSize: tall ? 63 : 72,
                  textAlign: "center",
                  letterSpacing: "-0.05em",
                  maxWidth: "88%",
                  textWrap: "balance",
                }}
              >
                {s.titles[i]}
              </div>
              <div
                style={{
                  ...reveal(frame, 65),
                  fontSize: tall ? 37 : 36,
                  color: c.muted,
                }}
              >
                {s.cta}
              </div>
            </>
          )}
        </div>
      ) : (
        <div
          style={{
            ...center,
            width: "100%",
            flexDirection: "column",
            gap: tall ? 130 : 83,
            transform: "translateY(" + (s.burnIn ? -50 : -12) + "px)",
          }}
        >
          {!s.burnIn && i !== 5 && title}
          <div
            style={{
              ...center,
              width: "100%",
              height:
                i === 4 ? (tall ? 920 : 530) : tall ? 540 : i === 5 ? 820 : 720,
            }}
          >
            <div
              style={{
                flexShrink: 0,
                transform:
                  "scale(" +
                  scale * (i === 4 || tall ? 1 : i === 5 ? 1.48 : 1.2) +
                  ")",
              }}
            >
              {i === 4 ? (
                <Agents {...props} tall={tall} />
              ) : tall || i === 5 ? (
                panel
              ) : (
                <Window
                  colors={c}
                  active={i === 1 && f < 57 ? 2 : i === 3 ? 4 : 3}
                >
                  {panel}
                </Window>
              )}
            </div>
          </div>
        </div>
      )}
    </AbsoluteFill>
  );
}
function Subtitles({ story: s }: { story: Film }) {
  const frame = useCurrentFrame(),
    { width, height } = useVideoConfig();
  const cues: Caption[] = s.seconds.map((sec, i) => {
    const start = sum(s.seconds.slice(0, i));
    return {
      text: s.titles[i] + (i === 6 ? "\n" + s.cta : ""),
      startMs: start * 1000 + (i === 0 ? 1700 : 400),
      endMs: (start + sec) * 1000 - 200,
      timestampMs: null,
      confidence: null,
    };
  });
  const cue = cues.find(
    (x) => x.startMs <= (frame * 1000) / 30 && x.endMs > (frame * 1000) / 30,
  );
  return cue ? (
    <div
      style={{
        ...center,
        position: "absolute",
        bottom: height > width ? 172 : 49,
        width: "100%",
        fontSize: height > width ? 38 : 40,
        whiteSpace: "pre-line",
        textAlign: "center",
      }}
    >
      <span
        style={{ background: "#111e", padding: "10px 20px", borderRadius: 12 }}
      >
        {cue.text}
      </span>
    </div>
  ) : null;
}
export function Launch(s: Film) {
  const { width, height } = useVideoConfig(),
    k = width > 1920 ? 2 : 1;
  return (
    <AbsoluteFill
      style={{
        background: s.colors.ground,
        fontFamily: sans,
        color: s.colors.ink,
        fontSize: 26,
      }}
    >
      <div
        style={{
          ...abs(),
          width: width / k,
          height: height / k,
          transformOrigin: "top left",
          transform: "scale(" + k + ")",
        }}
      >
        <TransitionSeries>
          {s.seconds.flatMap((seconds, i) => [
            i > 0 ? (
              <TransitionSeries.Transition
                key={"t" + i}
                presentation={fade()}
                timing={linearTiming({ durationInFrames: 10 })}
              />
            ) : null,
            <TransitionSeries.Sequence
              key={i}
              durationInFrames={seconds * 30 + (i === 6 ? 0 : 10)}
            >
              <Scene story={s} index={i} />
            </TransitionSeries.Sequence>,
          ])}
        </TransitionSeries>
        {s.burnIn && <Subtitles story={s} />}
      </div>
      {s.audio && (
        <>
          <Audio src={staticFile("bed.wav")} />
          <Series>
            {s.seconds.map((sec, i) => (
              <Series.Sequence key={i} durationInFrames={sec * 30}>
                {hits[i].map((a) => (
                  <Sequence
                    key={a}
                    from={Math.round((a * sec) / 6)}
                    durationInFrames={7}
                  >
                    <Audio src={staticFile("tick.wav")} volume={0.48} />
                  </Sequence>
                ))}
              </Series.Sequence>
            ))}
          </Series>
        </>
      )}
    </AbsoluteFill>
  );
}

```

## src/compositions/Onboard.tsx

```tsx
import { AbsoluteFill, useCurrentFrame, useVideoConfig } from "remotion";
import { sans, type Loop } from "../theme";
import { center } from "../ui/Kit";
import { Connect, Guard, Hud } from "../scenes/Actions";
import { Slice, Stack } from "../scenes/Changes";
import { ramp } from "../motion";
export function Onboard({
  index,
  settings: s,
}: {
  index: number;
  settings: Loop;
}) {
  const frame = useCurrentFrame(),
    { durationInFrames: n } = useVideoConfig();
  const Crop = [Connect, Slice, Stack, Guard, Hud][index];
  const reset = ramp(frame, n - 16, 15);
  const f = Math.min(158, (158 * frame) / (n - 48));
  return (
    <AbsoluteFill
      style={{
        ...center,
        background: s.transparent ? "transparent" : s.colors.ground,
        fontSize: 26,
        fontFamily: sans,
        color: s.colors.ink,
      }}
    >
      <AbsoluteFill style={{ ...center, opacity: 1 - reset }}>
        <Crop {...s} f={f} />
      </AbsoluteFill>
      {reset > 0 && (
        <AbsoluteFill style={{ ...center, opacity: reset }}>
          <Crop {...s} f={0} />
        </AbsoluteFill>
      )}
    </AbsoluteFill>
  );
}

```

## src/motion/index.ts

```ts
import { Easing, interpolate, spring } from "remotion";
import type { CSSProperties } from "react";

export const ease = Easing.bezier(0.22, 1, 0.36, 1);
export const ramp = (f: number, a: number, n = 22) =>
  interpolate(f, [a, a + n], [0, 1], {
    extrapolateLeft: "clamp",
    extrapolateRight: "clamp",
    easing: ease,
  });
export const settle = (f: number, a = 0) =>
  spring({
    fps: 30,
    frame: Math.max(0, f - a),
    config: { damping: 21, stiffness: 115, overshootClamping: true },
  });
export function reveal(f: number, a = 0): CSSProperties {
  const p = ramp(f, a);
  return {
    opacity: p,
    transform: "translateY(" + 16 * (1 - p) + "px)",
    filter: p < 0.999 ? "blur(" + 4 * (1 - p) + "px)" : undefined,
  };
}
export const sum = (a: number[]) => a.reduce((x, y) => x + y, 0);

```

## src/scenes/Actions.tsx

```tsx
import {
  FileLock2,
  ShieldCheck,
  Terminal,
  Pin,
  X,
  Zap,
  Upload,
} from "lucide-react";
import { mono, type Shot } from "../theme";
import { ramp, reveal } from "../motion";
import {
  abs,
  row,
  center,
  box,
  panel,
  Diff,
  Pointer,
  ok,
  logo,
} from "../ui/Kit";

export function Guard({ colors: c, labels: l, f, commits }: Shot) {
  const p = ramp(f, 16, 38),
    stop = ramp(f, 76, 18),
    move = ramp(f, 46, 33) - ramp(f, 79, 16) * 0.22;
  const message = commits[1].slice(
    0,
    Math.floor(Math.min(1, Math.max(0, (f - 96) / 48)) * commits[1].length),
  );
  return (
    <div style={{ ...panel(c), padding: 36 }}>
      <div style={{ ...row, fontSize: 27 }}>
        <ShieldCheck color={c.accent} size={32} />
        {l.limits}
      </div>
      <div style={{ ...row, marginTop: 17, color: c.muted, fontSize: 19 }}>
        Line limit
        <span style={{ marginLeft: "auto", marginRight: 30 }}>File limit</span>
      </div>
      <div style={{ ...row, marginTop: 4, fontFamily: mono, fontSize: 23 }}>
        <div
          style={{ width: 440, height: 7, borderRadius: 6, background: c.line }}
        >
          <div
            style={{
              position: "relative",
              background: c.accent,
              width: (0.3 + 0.5 * p) * 440,
              height: 7,
              borderRadius: 6,
            }}
          >
            <div
              style={{
                ...abs((0.3 + 0.5 * p) * 440 - 11, -8),
                borderRadius: 20,
                width: 23,
                height: 23,
                background: c.ink,
              }}
            />
          </div>
        </div>
        <span>{Math.round(30 + 50 * p)} LOC</span>
        <span
          style={{
            marginLeft: "auto",
            ...box(c.panel, c.line),
            padding: "10px 19px",
          }}
        >
          3 files
        </span>
      </div>
      <div style={{ ...abs(35, 200), color: c.muted, fontSize: 20 }}>
        {l.changes}
      </div>
      <div
        style={{
          ...abs(646, 198),
          width: 214,
          height: 129,
          borderLeft: "2px dashed " + (stop > 0.1 ? c.warning : c.line),
          ...center,
          color: c.muted,
        }}
      >
        Staging
      </div>
      <div
        style={{
          ...abs(35 + 400 * move, 244),
          ...row,
          ...box(c.card, stop > 0.1 ? c.warning : c.line),
          padding: 18,
          width: 202,
          fontFamily: mono,
        }}
      >
        <FileLock2 color={stop > 0.1 ? c.warning : c.muted} />
        .env
      </div>
      <div
        style={{
          ...abs(36, 265),
          ...reveal(f, 79),
          color: c.warning,
          fontSize: 21,
        }}
      >
        {l.blocked}
      </div>
      <div style={{ ...abs(36, 365), fontSize: 20, color: c.muted }}>
        {l.message}
      </div>
      <div
        style={{
          ...abs(36, 402),
          ...row,
          ...box(c.panel, c.line),
          padding: 20,
          fontFamily: mono,
          width: 824,
          height: 80,
          fontSize: 25,
        }}
      >
        {message}
        <span style={{ marginLeft: "auto" }}>{f >= 144 ? ok(c) : ""}</span>
      </div>
    </div>
  );
}
export function Connect({ colors: c, labels: l, agents, f }: Shot) {
  const waiting = f >= 55 && f < 108,
    done = f >= 108;
  return (
    <div
      style={{
        ...panel(c),
        background: c.panel,
        height: 322,
        padding: 42,
        borderRadius: 24,
      }}
    >
      <div style={{ ...row, fontSize: 38, fontWeight: 600 }}>
        {agents[3]}
        <div
          style={{
            ...row,
            ...reveal(f, 14),
            marginLeft: "auto",
            color: c.muted,
            fontSize: 22,
            fontWeight: 400,
          }}
        >
          <Terminal />
          {l.detected}
        </div>
      </div>
      <div
        style={{
          ...row,
          marginTop: 15,
          fontSize: 26,
          color: done ? c.success : c.muted,
        }}
      >
        {done ? l.connected : waiting ? "Awaiting approval" : "Not connected"}
      </div>
      <div
        style={{
          ...row,
          height: 70,
          fontFamily: mono,
          fontSize: 22,
          color: c.muted,
        }}
      >
        {waiting ? (
          <>{l.signIn} · codex login</>
        ) : done ? (
          <>
            <Terminal color={c.success} size={22} />
            session.ts
          </>
        ) : null}
      </div>
      <div
        style={{
          ...row,
          gap: 55,
          fontSize: 24,
          fontWeight: 500,
          marginTop: 28,
          color: c.accent,
        }}
      >
        <span>View local projects</span>
        <span>
          {done ? "Manage connection" : waiting ? "Check again" : "Connect"}
        </span>
      </div>
      <Pointer x={377} y={257} f={f} at={54} color={c.accent} />
    </div>
  );
}
export function Hud({ colors: c, labels: l, f }: Shot) {
  const open = ramp(f, 34, 16) - ramp(f, 106, 10),
    done = ramp(f, 116, 20);
  return (
    <div style={panel(c)}>
      <div style={{ opacity: 0.44 - open * 0.28 }}>
        <div
          style={{
            ...row,
            padding: 21,
            background: c.panel,
            fontFamily: mono,
            fontSize: 21,
          }}
        >
          session.ts
        </div>
        <Diff colors={c} count={13} plain />
      </div>
      <div style={{ ...abs(0, 61), ...center, width: 900 }}>
        {["Ctrl", "Shift", "K"].map((key, i) => (
          <div
            key={key}
            style={{
              ...reveal(f, i * 6),
              ...box(f > 20 + 5 * i && f < 43 ? c.accent : c.panel, c.line),
              color: f > 20 + 5 * i && f < 43 ? c.window : c.ink,
              padding: "10px 23px",
              fontSize: 24,
            }}
          >
            {key}
          </div>
        ))}
      </div>
      <div
        style={{
          ...abs(104, 157),
          ...box(c.panel, c.line),
          width: 690,
          padding: 20,
          opacity: open,
          transform: "translateY(" + 16 * (1 - open) + "px)",
          boxShadow: "0 22px 55px #0007",
        }}
      >
        <div
          style={{
            ...row,
            paddingBottom: 15,
            borderBottom: "1px solid " + c.line,
            fontSize: 22,
            fontWeight: 600,
          }}
        >
          <Zap color={c.warning} size={21} />
          Otto Quick HUD
          <Pin style={{ marginLeft: "auto" }} size={20} />
          <X size={22} />
        </div>
        <div
          style={{ ...row, padding: "17px 0", fontSize: 19, color: c.muted }}
        >
          Sessions
          <span style={{ fontFamily: mono, marginLeft: "auto" }}>
            Branch: auth/session
          </span>
        </div>
        <div
          style={{
            ...row,
            ...box(c.window, c.line),
            padding: 15,
            fontSize: 21,
            borderRadius: 8,
          }}
        >
          feat<span style={{ color: c.muted }}>(scope)</span>
          <span style={{ color: c.muted }}>Commit summary…</span>
          <span style={{ marginLeft: "auto", color: c.muted }}>Commit</span>
        </div>
        <div
          style={{
            ...row,
            ...box(c.card, f > 74 ? c.accent : c.line),
            marginTop: 20,
            width: "fit-content",
            marginLeft: "auto",
            fontSize: 21,
            padding: "12px 16px",
            borderRadius: 9,
          }}
        >
          <Upload size={22} />
          {l.command}
        </div>
      </div>
      <Pointer f={f} at={97} x={665} y={386} color={c.accent} />
      <div
        style={{
          ...abs(140, 158),
          ...box(c.panel, c.line),
          padding: 32,
          width: 620,
          opacity: done,
        }}
      >
        <div style={row}>
          {logo(33)}
          {l.updated}
          <span style={{ marginLeft: "auto" }}>{ok(c)}</span>
        </div>
        <div style={{ ...row, marginTop: 25, gap: 0 }}>
          {[41, 42, 43, 44].map((n, i) => (
            <div key={n} style={{ ...row, ...reveal(f, 115 + 6 * i), gap: 0 }}>
              <div
                style={{
                  ...box(c.card, c.line),
                  padding: 14,
                  fontFamily: mono,
                  color: c.accent,
                }}
              >
                #{n}
              </div>
              {i < 3 && (
                <div style={{ height: 2, width: 53, background: c.accent }} />
              )}
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}

```

## src/scenes/Brand.tsx

```tsx
import { Terminal, Check } from "lucide-react";
import { type Shot } from "../theme";
import { abs, center, box, logo } from "../ui/Kit";
import { ramp, reveal } from "../motion";
export function Agents({
  f,
  agents,
  labels,
  colors: c,
  tall,
}: Shot & { tall: boolean }) {
  const w = tall ? 900 : 1530,
    h = tall ? 920 : 530,
    cx = w / 2,
    cy = tall ? 450 : 328;
  const spots = agents.map((_, i) =>
    tall
      ? {
          x: i === 4 ? 450 : 232 + 436 * (i % 2),
          y: i === 4 ? 100 : i < 2 ? 245 : 660,
        }
      : { x: 153 + i * 306, y: 80 },
  );
  return (
    <div style={{ width: w, height: h, position: "relative" }}>
      <svg width={w} height={h} style={abs()}>
        {spots.map(({ x, y }, i) => (
          <path
            key={i}
            d={
              "M" +
              x +
              " " +
              y +
              " C" +
              x +
              " " +
              (y + cy) / 2 +
              " " +
              cx +
              " " +
              (y + cy) / 2 +
              " " +
              cx +
              " " +
              cy
            }
            pathLength={1}
            strokeDasharray="1"
            strokeDashoffset={1 - ramp(f, 36 + i * 6, 45)}
            stroke={c.accent}
            strokeOpacity=".65"
            strokeWidth="2"
            fill="none"
          />
        ))}
      </svg>
      {spots.map(({ x, y }, i) => (
        <div
          key={i}
          style={{
            ...abs(x - (tall ? 183 : 139), y - 46),
            ...center,
            ...box(c.panel, c.line),
            ...reveal(f, i * 6),
            width: tall ? 366 : 278,
            height: 92,
            fontSize: tall ? 34 : 27,
          }}
        >
          {f > 78 + i * 6 ? (
            <Check color={c.success} />
          ) : (
            <Terminal color={c.muted} />
          )}
          {agents[i]}
        </div>
      ))}
      <div
        style={{
          ...abs(cx - 140, cy - 63),
          ...center,
          ...box(c.window, c.line),
          ...reveal(f, 30),
          height: 126,
          width: 280,
          fontSize: 52,
          fontWeight: 600,
          boxShadow: "0 0 75px #60cdff10",
        }}
      >
        {logo(61)}Otto
      </div>
      <div
        style={{
          ...abs(0, h - 85),
          ...center,
          ...reveal(f, 114),
          width: w,
          color: c.accent,
          fontSize: tall ? 38 : 30,
        }}
      >
        <span style={{ ...box(c.window, c.line), padding: "15px 30px" }}>
          {labels.price}
        </span>
      </div>
    </div>
  );
}

```

## src/scenes/Changes.tsx

```tsx
import {
  GitCommitHorizontal,
  GitPullRequest,
  GripVertical,
  FileCode2,
} from "lucide-react";
import { mono, type Shot } from "../theme";
import { ramp, settle, reveal } from "../motion";
import { abs, row, box, panel, Diff, Pointer } from "../ui/Kit";
const sizes = [68, 74, 52, 46];
export function Slice({ f, colors: c, commits, labels }: Shot) {
  const total = sizes.reduce(
    (a, n, i) => a + Math.round(n * ramp(f, 58 + i * 7, 30)),
    0,
  );
  return (
    <div style={panel(c)}>
      <div style={{ ...row, margin: "24px 32px", height: 40 }}>
        {f < 57 ? (
          labels.changes
        ) : (
          <div style={{ fontWeight: 600 }}>
            Stack
            <div style={{ fontSize: 16, fontWeight: 400, color: c.muted }}>
              sessions / main
            </div>
          </div>
        )}
        <span
          style={{
            marginLeft: "auto",
            fontFamily: mono,
            color: c.muted,
            fontSize: 21,
          }}
        >
          {400 - total} LOC remaining
        </span>
        <span
          style={{
            ...row,
            gap: 0,
            fontSize: 17,
            ...box(c.window, c.line),
            borderRadius: 30,
            overflow: "hidden",
          }}
        >
          <span
            style={{
              background: "#ffc332",
              color: c.ground,
              padding: "8px 15px",
            }}
          >
            Stack
          </span>
          <span style={{ padding: "8px 15px" }}>DAG</span>
        </span>
      </div>
      {commits.map((title, i) => {
        const a = 36 + i * 7,
          p = settle(f, a),
          q = ramp(f, a + 22, 30);
        return (
          <div
            key={i}
            style={{
              ...abs(20 * p, 84 + i * (78 + 31 * p)),
              width: 898 - 40 * p,
              height: 78 + 20 * p,
              overflow: "hidden",
              borderRadius: 13 * p,
              background: c.card,
            }}
          >
            <div style={{ opacity: 1 - ramp(f, a, 14) }}>
              <Diff colors={c} offset={i * 2 + 1} count={2} />
            </div>
            <div
              style={{
                ...abs(),
                ...row,
                width: "100%",
                height: "100%",
                padding: 23,
                opacity: p,
                border: "1px solid " + (i === 0 ? "#426575" : c.line),
                borderRadius: 13,
              }}
            >
              <div style={{ fontSize: 24, fontWeight: 600 }}>
                {title}
                <div
                  style={{
                    fontFamily: mono,
                    fontSize: 18,
                    fontWeight: 400,
                    color: c.muted,
                    marginTop: 6,
                  }}
                >
                  {branches[i]}
                </div>
              </div>
              <div
                style={{
                  marginLeft: "auto",
                  width: 190,
                  fontFamily: mono,
                  fontSize: 19,
                }}
              >
                {Math.round(sizes[i] * q)} / 80 LOC
                <div
                  style={{
                    height: 5,
                    background: c.line,
                    borderRadius: 5,
                    marginTop: 10,
                  }}
                >
                  <div
                    style={{
                      width: ((sizes[i] * q) / 80) * 100 + "%",
                      height: 5,
                      background: c.accent,
                      borderRadius: 5,
                    }}
                  />
                </div>
              </div>
            </div>
          </div>
        );
      })}
      <div
        style={{ opacity: 1 - ramp(f, 34, 9), ...abs(0, 396), width: "100%" }}
      >
        <Diff colors={c} offset={9} count={4} />
      </div>
    </div>
  );
}
const branches = [
  "otto/atomic-1-feat",
  "otto/atomic-2-fix",
  "otto/atomic-3-test",
  "otto/atomic-4-docs",
];
function Graph({ f, colors: c, commits }: Shot) {
  const points = [
    [24, 187],
    [324, 108],
    [624, 108],
    [324, 325],
  ];
  return (
    <div style={panel(c)}>
      <div style={{ ...row, margin: "15px 26px" }}>
        <div style={{ fontWeight: 600 }}>
          Stack
          <div style={{ fontSize: 16, color: c.muted, fontWeight: 400 }}>
            sessions / main
          </div>
        </div>
        <div
          style={{
            ...row,
            gap: 0,
            fontSize: 17,
            ...box(c.window, c.line),
            borderRadius: 30,
            overflow: "hidden",
            marginLeft: "auto",
          }}
        >
          <span style={{ padding: "8px 15px" }}>Stack</span>
          <span
            style={{
              background: "#ffc332",
              color: c.ground,
              padding: "8px 15px",
            }}
          >
            DAG
          </span>
        </div>
      </div>
      <div
        style={{
          ...abs(24, 434),
          ...box(c.window, c.line),
          padding: "12px 18px",
          fontSize: 17,
          fontWeight: 600,
          borderRadius: 6,
        }}
      >
        Split selected changes
      </div>
      <svg style={abs()} width={900} height={540}>
        {[
          "M274 269 C302 269 296 190 324 190",
          "M574 190 H624",
          "M274 269 C307 269 291 407 324 407",
        ].map((d, i) => (
          <path
            key={d}
            d={d}
            stroke="#63747b"
            strokeWidth={3}
            fill="none"
            pathLength={1}
            strokeDasharray="1"
            strokeDashoffset={1 - ramp(f, 6 + 6 * i, 22)}
          />
        ))}
      </svg>
      {points.map(([x, y], i) => (
        <div
          key={i}
          style={{
            ...abs(x, y),
            ...reveal(f, 6 * i),
            ...box(i ? c.card : c.panel, i ? c.line : "#426575"),
            padding: 16,
            width: 250,
            height: 164,
            borderRadius: 12,
          }}
        >
          {i < 3 && (
            <span style={{ ...abs(0, -28), fontSize: 16, color: c.muted }}>
              {i ? "Depends · " + (i + 1) : "Base"}
            </span>
          )}
          <div
            style={{
              height: 57,
              fontSize: 21,
              fontWeight: 500,
              lineHeight: 1.22,
            }}
          >
            {commits[i]}
          </div>
          <div style={{ fontFamily: mono, fontSize: 17, color: c.muted }}>
            {branches[i]}
          </div>
          <div
            style={{
              ...row,
              fontSize: 16,
              marginTop: 17,
              color: c.muted,
              gap: 5,
            }}
          >
            {[2, 3, 2, 1][i]} {i === 3 ? "file" : "files"} · +{sizes[i] - 6} −6
            <span
              style={{
                ...reveal(f, 21 + 5 * i),
                marginLeft: "auto",
                color: c.accent,
              }}
            >
              #{41 + i}
            </span>
          </div>
        </div>
      ))}
    </div>
  );
}
export function Stack(props: Shot) {
  const { f, colors: c, commits, labels } = props;
  const swap = ramp(f, 61, 12);
  return (
    <div style={{ position: "relative", width: 900, height: 540 }}>
      {swap < 1 && (
        <div style={{ ...abs(), opacity: 1 - swap }}>
          <Graph {...props} />
        </div>
      )}
      {swap > 0 && (
        <div style={{ ...abs(0, 16 * (1 - swap)), opacity: swap }}>
          <Order
            f={f}
            colors={c}
            commits={commits}
            labels={labels}
            agents={props.agents}
          />
        </div>
      )}
    </div>
  );
}
function Order({ f, colors: c, commits, labels }: Shot) {
  const drag = settle(f, 99),
    lift = ramp(f, 89, 13) - ramp(f, 125, 14);
  const nodes = commits.map((_, i) => {
    const p = settle(f, 7 * i + 5);
    return {
      x:
        66 +
        (1 - p) * i * 40 +
        (i === 3 ? 86 * (1 - drag) + 42 * lift : 0) +
        (i === 2 ? 86 * drag : 0),
      y: 119 + i * 109 + (i === 3 ? -109 * drag : i === 2 ? 109 * drag : 0),
    };
  });
  return (
    <div
      style={{
        ...panel(c),
        backgroundImage: "radial-gradient(" + c.line + " 1px,transparent 1px)",
        backgroundSize: "20px 20px",
      }}
    >
      <div style={{ ...row, margin: "17px 35px" }}>
        {labels.canvas}
        <span style={{ fontSize: 20, color: c.muted }}>Commit order</span>
        <span style={{ marginLeft: "auto", fontSize: 18, color: c.muted }}>
          Reset order
        </span>
        <span
          style={{
            ...box(c.accent, c.accent),
            borderRadius: 8,
            padding: "6px 16px",
            fontSize: 18,
            color: c.window,
          }}
        >
          Preview rebase
        </span>
      </div>
      <svg style={abs()} width="900" height="540">
        {nodes.map(({ x, y }, i) => {
          const from =
            i === 0
              ? { x: 66, y: 66 }
              : i === 3
                ? { x: 66, y: 119 + 109 * drag }
                : nodes[i - 1];
          const path =
            "M" +
            from.x +
            " " +
            from.y +
            " C" +
            from.x +
            " " +
            (from.y + 55) +
            " " +
            x +
            " " +
            (y - 65) +
            " " +
            x +
            " " +
            y;
          return (
            <g key={i}>
              <path
                d={path}
                stroke={c.accent}
                fill="none"
                strokeWidth={3}
                pathLength={1}
                strokeDasharray="1"
                strokeDashoffset={1 - ramp(f, 13 + 7 * i, 32)}
              />
              <circle
                cx={x}
                cy={y}
                r="9"
                fill={c.window}
                stroke={c.accent}
                strokeWidth="4"
              />
            </g>
          );
        })}
      </svg>
      {nodes.map(({ x, y }, i) => (
        <div
          key={i}
          style={{
            ...abs(x + 30, y - 43),
            ...row,
            ...box(c.card, i === 3 && lift > 0.1 ? c.accent : c.line),
            width: 660,
            height: 86,
            padding: 18,
            fontSize: 24,
            opacity: ramp(f, 7 * i),
            boxShadow: i === 3 ? "0 10px 18px #0005" : "",
          }}
        >
          <GripVertical color={c.muted} />
          <div>
            {commits[i]}
            <div
              style={{
                fontSize: 17,
                fontFamily: mono,
                color: c.muted,
                marginTop: 4,
              }}
            >
              {branches[i]}
            </div>
          </div>
          <span
            style={{
              ...row,
              ...reveal(f, 44 + i * 6),
              marginLeft: "auto",
              color: c.accent,
              fontFamily: mono,
              fontSize: 21,
            }}
          >
            <GitPullRequest size={22} />#{41 + i}
          </span>
        </div>
      ))}
      <Pointer
        f={f}
        at={92}
        x={nodes[3].x + 64}
        y={nodes[3].y + 6}
        color={c.accent}
      />
    </div>
  );
}

```

## src/ui/Kit.tsx

```tsx
import type { CSSProperties, ReactNode } from "react";
import { Img, staticFile } from "remotion";
import {
  Search,
  Plus,
  Files,
  Layers,
  ChevronLeft,
  ChevronRight,
  Laptop,
  Ellipsis,
  Menu,
  Terminal,
  Settings2,
  GitBranch,
  Check,
  PanelLeft,
  ArrowLeft,
  ArrowRight,
  Minus,
  Square,
  X,
  ChevronDown,
} from "lucide-react";
import { ramp } from "../motion";
import { mono, type Design } from "../theme";
export const abs = (left = 0, top = 0): CSSProperties => ({
  position: "absolute",
  left,
  top,
});
export const row: CSSProperties = {
  display: "flex",
  alignItems: "center",
  gap: 16,
};
export const center: CSSProperties = { ...row, justifyContent: "center" };
export const box = (
  background: string,
  borderColor: string,
): CSSProperties => ({
  background,
  border: "1.5px solid " + borderColor,
  borderRadius: 16,
});
export const logo = (size: number) => (
  <Img src={staticFile("otto.svg")} style={{ width: size, height: size }} />
);
export const panel = (c: Design["colors"]): CSSProperties => ({
  ...box(c.window, c.line),
  width: 900,
  height: 540,
  position: "relative",
  overflow: "hidden",
  boxShadow: "0 20px 50px #0004",
});
export function Window({
  children,
  colors: c,
  active,
}: {
  children: ReactNode;
  colors: Design["colors"];
  active: number;
}) {
  const names = [
    "New",
    "Search",
    "Working changes",
    "Commit stack",
    "Checks",
    "Review & publish",
    "Sync & recovery",
    "Connected editors",
    "More",
  ];
  const icons = [
    Plus,
    Search,
    Files,
    Layers,
    Check,
    ChevronRight,
    ChevronLeft,
    Laptop,
    Ellipsis,
  ];
  return (
    <div
      style={{
        ...box(c.light, c.line),
        overflow: "hidden",
        boxShadow: "0 24px 64px #0005",
      }}
    >
      <div
        style={{
          ...row,
          height: 43,
          padding: "0 16px",
          gap: 20,
          color: c.muted,
        }}
      >
        {logo(27)}
        <Menu size={17} />
        <PanelLeft size={17} />
        <ChevronLeft size={18} />
        <ChevronRight size={18} />
        <div
          style={{
            ...row,
            ...box(c.panel, c.panel),
            borderRadius: 7,
            gap: 10,
            paddingRight: 12,
          }}
        >
          <span
            style={{
              ...center,
              padding: "5px 12px",
              background: c.line,
              borderRadius: 5,
            }}
          >
            <Layers size={15} color={c.ink} />
          </span>
          <Terminal size={15} />
        </div>
        <Terminal style={{ marginLeft: "auto" }} size={17} />
        <Minus size={17} />
        <Square size={14} />
        <X size={17} />
      </div>
      <div style={{ ...row, gap: 0 }}>
        <div
          style={{
            width: 248,
            height: 540,
            padding: "7px 9px",
            fontSize: 16,
            color: c.muted,
            borderRight: "1px solid " + c.line,
          }}
        >
          {names.map((text, i) => {
            const Icon = icons[i];
            const on = i === active;
            return (
              <div
                key={text}
                style={{
                  ...row,
                  height: 36,
                  gap: 13,
                  paddingLeft: 13,
                  borderLeft: "2px solid " + (on ? c.accent : "transparent"),
                  background: on ? "#253239" : "transparent",
                  borderRadius: 6,
                  color: on ? c.ink : c.muted,
                  fontWeight: on ? 600 : 400,
                }}
              >
                <Icon size={16} color={on ? c.accent : c.muted} />
                {text}
              </div>
            );
          })}
          <div
            style={{
              borderTop: "1px solid " + c.line,
              margin: "8px 0",
              paddingTop: 9,
            }}
          >
            <div
              style={{
                ...row,
                background: "#253239",
                fontSize: 14,
                padding: "8px 9px",
                borderRadius: 7,
              }}
            >
              <ChevronRight size={14} />
              Recent sessions<span style={{ marginLeft: "auto" }}>1</span>
            </div>
          </div>
          <div style={{ fontSize: 13, paddingLeft: 10 }}>Today</div>
          <div style={{ margin: "12px 10px", color: c.ink }}>
            Live grouping · 12:30
            <div style={{ fontSize: 13, color: c.muted, marginTop: 5 }}>
              sessions · main
            </div>
          </div>
          <div
            style={{
              ...row,
              padding: "12px 10px",
              borderTop: "1px solid " + c.line,
              fontSize: 14,
            }}
          >
            <span
              style={{
                ...center,
                width: 24,
                height: 24,
                borderRadius: 20,
                background: c.line,
              }}
            >
              {logo(16)}
            </span>
            Local daemon
            <Settings2 size={16} style={{ marginLeft: "auto" }} />
          </div>
        </div>
        {children}
      </div>
    </div>
  );
}

export function Pointer({
  x,
  y,
  f,
  at,
  color,
}: {
  x: number;
  y: number;
  f: number;
  at: number;
  color: string;
}) {
  const p = ramp(f, at - 32, 32),
    q = ramp(f, at, 17);
  return (
    <div
      style={{
        ...abs(
          x + 150 * (1 - p),
          y + 88 * (1 - p) - 42 * Math.sin(p * Math.PI),
        ),
        opacity: ramp(f, at - 32, 8) * (1 - ramp(f, at + 48, 10)),
        zIndex: 10,
      }}
    >
      <div
        style={{
          ...abs(-34, -34),
          width: 68,
          height: 68,
          borderRadius: 50,
          border: "3px solid " + color,
          opacity: 1 - q,
          transform: "scale(" + q + ")",
        }}
      />
      <svg width="39" height="47" viewBox="0 0 39 47">
        <path
          d="M3 3L33 26 19 28 11 40Z"
          fill="white"
          stroke="#141414"
          strokeWidth="3"
          strokeLinejoin="round"
        />
      </svg>
    </div>
  );
}
const lines = [
  'import { Session } from "./session"',
  "const ttl = 3600",
  "const ttl = 900",
  "export async function refresh(id: string) {",
  "  const user = cache.get(id)",
  "  const session = await store.read(id)",
  "  if (!session) return null",
  "  const token = await renew(session)",
  "  return store.save(id, token)",
  "}",
  'describe("session", () => {',
  '  it("renews expired tokens", async () => {',
  "    const before = await signIn()",
  "    clock.advance(ttl)",
  "    expect(cache.size).toBe(0)",
  "    const after = await refresh(before.id)",
  "    expect(after).toBeDefined()",
  "  })",
  "})",
];
export function Diff({
  colors: c,
  offset = 0,
  count = 10,
  plain = false,
}: Pick<Design, "colors"> & {
  offset?: number;
  count?: number;
  plain?: boolean;
}) {
  return (
    <div
      style={{
        fontFamily: mono,
        fontSize: 22,
        lineHeight: "39px",
        whiteSpace: "pre",
      }}
    >
      {Array.from({ length: count }, (_, i) => {
        const j = (i + offset) % lines.length,
          del = [1, 4, 14].includes(j),
          changed = !plain && (del || [2, 5, 6, 7, 8, 15, 16].includes(j));
        return (
          <div
            key={i}
            style={{
              ...row,
              height: 39,
              background: changed ? (del ? c.remove : c.add) : "",
              color: changed ? c.ink : c.muted,
            }}
          >
            <span style={{ width: 67, textAlign: "right", opacity: 0.6 }}>
              {101 + offset + i}
            </span>
            <span style={{ width: 20, color: del ? c.error : c.success }}>
              {changed ? (del ? "−" : "+") : ""}
            </span>
            {lines[j]}
          </div>
        );
      })}
    </div>
  );
}
export const ok = (c: Design["colors"]) => (
  <Check size={26} color={c.success} />
);

```

## public/captions.json

```json
[
  {
    "text": "Your agent writes.",
    "startMs": 1700,
    "endMs": 4800,
    "timestampMs": null,
    "confidence": null
  },
  {
    "text": "Otto slices it into atomic commits.",
    "startMs": 5400,
    "endMs": 13800,
    "timestampMs": null,
    "confidence": null
  },
  {
    "text": "Stacked PRs that stay in order.",
    "startMs": 14400,
    "endMs": 23800,
    "timestampMs": null,
    "confidence": null
  },
  {
    "text": "Safe by default.",
    "startMs": 24400,
    "endMs": 32800,
    "timestampMs": null,
    "confidence": null
  },
  {
    "text": "Bring the subscriptions you already have.",
    "startMs": 33400,
    "endMs": 41800,
    "timestampMs": null,
    "confidence": null
  },
  {
    "text": "Ctrl + Shift + K",
    "startMs": 42400,
    "endMs": 49800,
    "timestampMs": null,
    "confidence": null
  },
  {
    "text": "Your agent writes. Otto organizes.\nDownload for Windows, macOS and Linux",
    "startMs": 50400,
    "endMs": 57800,
    "timestampMs": null,
    "confidence": null
  }
]
```

## public/Otto.srt

```srt
1
00:00:01,700 --> 00:00:04,800
Your agent writes.

2
00:00:05,400 --> 00:00:13,800
Otto slices it into atomic commits.

3
00:00:14,400 --> 00:00:23,800
Stacked PRs that stay in order.

4
00:00:24,400 --> 00:00:32,800
Safe by default.

5
00:00:33,400 --> 00:00:41,800
Bring the subscriptions you already have.

6
00:00:42,400 --> 00:00:49,800
Ctrl + Shift + K

7
00:00:50,400 --> 00:00:57,800
Your agent writes. Otto organizes.
Download for Windows, macOS and Linux

```

## public/otto.svg

```svg
<svg preserveAspectRatio="none" overflow="visible" style="display: block;" width="23" height="24" viewBox="0 0 23 24" fill="none" xmlns="http://www.w3.org/2000/svg">
<g id="Otto logo">
<path id="Vector" d="M0.58032 7.59383L0.251472 8.37715L0.0773759 9.05168L0 9.63917L0.019344 10.6836L0.154752 11.4234L0.444912 12.2502L0.889823 13.0118L1.00589 13.1423L1.10261 13.1641L1.52817 12.8377L1.08326 12.1632L0.831791 11.5757L0.638352 10.7271L0.599664 10.379V9.79148L0.696383 9.07344L0.889823 8.42067L1.17998 7.81142L1.54752 7.26745L2.03112 6.74524L2.63078 6.2883L3.05635 6.04896L3.67536 5.83137L4.13961 5.74433L4.79731 5.76609L5.24222 5.89665L5.59041 6.07072L5.88057 6.31006L6.07401 6.52765L6.22876 6.767L6.34483 7.0281L6.4222 7.37625V7.72439L6.36417 8.00725L6.15139 8.42067L5.95795 8.63826L5.72582 8.81233L5.41632 8.94288L5.16484 8.9864L4.87468 8.96464L4.58452 8.83409L4.3524 8.52946L4.33305 8.18132L4.37174 8.02901L4.29436 7.98549L4.12027 8.02901L3.94617 8.15956L3.84945 8.35539L3.83011 8.63826L3.88814 8.85585L3.96552 9.00816L4.23633 9.33454L4.42977 9.48685L4.87468 9.7262L4.89403 10.0961L5.01009 10.5748L5.1455 10.9012L5.37763 11.2711L5.60976 11.5322L5.89992 11.7498L6.24811 11.9238L6.55761 12.0109H6.71236L6.7704 12.0544L6.38352 12.2937L6.03532 12.4243L5.47435 12.5331H5.20353L4.77796 12.4678L4.10092 12.2067L3.88814 12.5113L3.65601 12.7507L2.74685 13.4687L2.43734 13.7951L2.20521 14.165L2.03112 14.6219L1.97309 14.9483V15.5141L2.03112 15.8622L2.12784 16.1668L2.34062 16.602L2.74685 17.1024L2.99832 17.2983L3.46257 17.5159L3.75273 17.5811H4.21699L4.56518 17.5159L4.95206 17.3853L5.28091 17.233L5.6291 17.0154L5.64844 17.0589L5.43566 17.4723L5.3196 17.8422L5.01009 18.0816L4.64256 18.2992L4.21699 18.4733L3.67536 18.5821H3.24979L2.97897 18.5385L2.59209 18.408L2.26325 18.2339L1.95374 17.9946L1.52817 17.4723L1.39277 17.233L1.23802 16.8413L1.12195 16.3844L1.08326 16.0363V15.5793L1.19933 14.9701L1.37342 14.5131L1.68293 14.0127L2.01177 13.6428L2.35997 13.3382L3.44323 12.5984L3.77208 12.3373L4.00421 12.0762L4.15896 11.7715V11.4016L4.13961 11.3364L4.00421 11.184L3.84945 11.1623L3.75273 11.2493L3.71405 11.5975L3.61733 11.728L3.50126 11.7933L3.26913 11.5322L3.01766 11.1188L2.86291 10.7271L2.70816 10.0743L2.68881 9.33454L2.74685 8.92112L2.84357 8.57298L3.03701 8.11605L3.30782 7.70263L3.53995 7.44152L3.94617 7.11514L4.4878 6.87579L4.81665 6.85403L5.10681 6.96283L5.3196 7.20218L5.41632 7.46328V7.85494L5.3196 8.13781L5.10681 8.46419H5.24222L5.455 8.35539L5.6291 8.13781L5.74516 7.83318L5.76451 7.41976L5.72582 7.22394L5.6291 6.98459L5.455 6.74524L5.30025 6.61469L4.99075 6.46238L4.68124 6.3971L4.12027 6.41886L3.77208 6.50589L3.26913 6.72348L2.99832 6.89755L2.53406 7.28921L2.10849 7.81142L1.83768 8.29012L1.62489 8.85585L1.52817 9.29103L1.48949 9.57389V10.3137L1.60555 10.9665L1.77965 11.5104L2.03112 12.0326L2.35997 12.5113L1.48949 13.1423L1.02523 13.6428L0.831791 13.9039L0.599664 14.3173L0.38688 14.883L0.29016 15.3182L0.251472 16.0363L0.328848 16.6238L0.425568 16.9937L0.754415 17.6899L1.04458 18.0816L1.37342 18.408L1.72161 18.6691L2.08915 18.8649L2.37931 18.9737L2.76619 19.0607H3.61733L4.10092 18.952L4.44912 18.8214L4.95206 18.5603L5.20353 18.3862L5.22288 18.4733L5.18419 18.7344V19.2783L5.26156 19.9529L5.47435 20.7579L5.64844 21.1714L5.99664 21.8024L6.36417 22.3028L6.82843 22.8033L7.54416 23.3472L7.96972 23.5866L8.45332 23.7824L9.0143 23.9347L9.45921 24H10.3297L10.6779 23.9565L11.3743 23.7824L11.9546 23.5431L12.4575 23.2602L12.9411 22.8903L13.3087 22.5204L13.5988 22.1287L13.8696 21.563L14.005 21.0408V20.1052L14.1405 20.1922L15.127 20.6274L15.4558 20.8667L15.688 21.2149L15.7653 21.476L15.7847 21.8024L15.746 22.0199L15.6493 22.2593L15.5332 22.4334L15.3011 22.651L15.0883 22.7597L14.8175 22.7815L14.7014 22.8903L14.6821 23.0861L14.7208 23.1949L14.8175 23.3037L14.9336 23.369H15.4365L15.6106 23.3037L16.0555 23.0209L16.3457 22.7162L16.5585 22.3898L16.6745 22.107L16.7325 21.8459V21.3454L16.6552 21.0408L16.6745 20.9973L16.8873 21.1061L17.4676 21.3019L17.9899 21.3889L18.7637 21.3672L19.3053 21.2366L20.0017 20.9102L20.4466 20.5839L20.7368 20.301L20.9495 20.0399L21.3171 19.4089L21.4138 19.1695L21.5492 18.6473L21.5879 18.2992V17.8422L21.5105 17.3418L21.2977 16.689L20.9882 16.1233L20.5046 15.5358L19.905 15.0571L19.4794 14.8178L19.4987 14.7743L19.7502 14.7307L20.021 14.6219L20.2918 14.4696L20.6207 14.2085L21.1043 13.621L21.3364 13.2076L21.5299 12.7289L21.6846 12.1197L21.7426 11.6845L21.7233 10.7489L21.6266 10.3137L21.5299 10.0308L21.3944 9.74796L21.1817 9.44334L20.9689 9.22575L20.7368 9.05168L20.4272 8.89937L20.0984 8.81233L19.5761 8.79057L19.0345 8.92112L18.725 9.09519L18.3574 9.4651L18.1833 9.79148L18.0866 10.1831V10.5313L18.1447 10.7706L18.3381 11.0752L18.4348 11.1405L18.6089 11.184L18.6283 11.1623L18.5315 11.0317L18.4155 10.7053V10.379L18.4542 10.2049L18.6283 9.85675L18.8604 9.59565L19.1892 9.37806L19.6341 9.24751L20.0791 9.29103L20.2918 9.37806L20.5433 9.55213L20.8722 9.96555L21.0463 10.4007L21.1236 10.9012L21.1043 11.4234L21.0076 11.8803L20.7754 12.4896L20.5433 12.903L20.3886 13.1206L19.9436 13.5993L19.6148 13.8386L19.1119 14.078L18.725 14.165L18.1447 14.1868L17.545 14.0997L16.984 13.9257L16.5971 13.7516L16.1522 13.4905L16.7325 13.4034L17.1775 13.1859L17.3709 13.0335L17.5837 12.7942L17.7384 12.5113L17.8158 12.2502L18.2994 12.4243L18.8604 12.4461L19.2666 12.3155L19.6535 12.0544L19.8663 11.8151L20.0597 11.3799L20.0791 11.0535L20.021 10.8359L19.9436 10.6836L19.8276 10.553L19.6535 10.4442H19.402L19.344 10.5095L19.4601 10.7271V10.9229L19.3633 11.1405L19.1699 11.3581L18.9571 11.4887L18.8024 11.5322H18.4929L18.3574 11.4887L18.0866 11.3146L17.9319 11.1405L17.7384 10.7924L17.6417 10.3354L17.6611 9.90027L17.7384 9.57389L17.8738 9.24751L18.0093 9.02992L18.3768 8.6165L18.6669 8.39891L19.0151 8.22484L19.5374 8.09429H20.0791L20.4272 8.15956L20.7754 8.29012L21.201 8.52946L21.4138 8.70354L21.7813 9.09519L22.0328 9.4651L22.2456 9.90027L22.381 10.3137L22.4971 10.9012L22.5357 11.4451L22.4971 12.0979L22.4003 12.6419L22.2456 13.1641L22.0135 13.7081L21.6072 14.3391L21.2204 14.7743L20.9882 14.9918L20.582 15.2965L20.8528 15.5576H20.8915L21.2397 15.34L21.5685 15.0789L22.0328 14.5784L22.3423 14.1215L22.6712 13.447L22.8839 12.7507L23 11.9674V11.0752L22.8646 10.2049L22.6131 9.42158L22.2649 8.74705L22.0135 8.39891L21.7233 8.07253L21.5105 7.8767L21.1043 7.59383L20.4272 7.31097L19.9243 7.22394H19.4794L19.0538 7.28921L18.6283 7.41976L18.3188 7.57208L18.2994 7.55032L18.5122 7.15866L18.725 6.63645L18.9184 5.85313L18.9764 5.35267V4.65639L18.8797 3.96011L18.783 3.59021L18.5702 3.00272L18.3381 2.54578L18.106 2.17588L17.545 1.50136L17.1775 1.17498L16.6745 0.826836L15.9975 0.500453L15.2431 0.282865L14.3919 0.19583L13.6762 0.261106L12.9024 0.456936L12.2447 0.739801L11.6257 1.1097L11.1421 1.4796L10.7553 1.82774L10.1943 2.45875L9.86543 2.91568L9.53658 3.48141L9.24643 4.11242L9.0143 4.85222L8.87889 5.61378L8.78217 5.96192L8.56939 6.48413L8.12447 7.37625L8.02775 7.70263V8.37715L8.22119 9.07344L8.27923 9.44334L8.24054 9.81324L8.16316 10.0308L7.96972 10.3137L7.62153 10.5748L7.35071 10.6618H6.98318L6.75105 10.5966L6.55761 10.4878L6.40286 10.3572L6.19008 10.0743L6.05467 9.68268V9.44334L6.48024 9.20399L6.65433 9.07344L6.92515 8.79057L7.09924 8.50771L7.21531 8.2466L7.33137 7.72439L7.31203 7.20218L7.27334 6.98459L7.13793 6.57117L6.86712 6.07072L6.48024 5.61378L6.2868 5.43971L6.30614 5.37443L6.71236 4.89574L7.00252 4.63463L8.20185 3.78604L8.66611 3.39438L8.87889 3.15503L9.13036 2.76337L9.30446 2.30644L9.36249 1.89302L9.34315 1.61015L9.24643 1.26201L9.14971 1.04442L8.97561 0.761559L8.70479 0.456936L8.51135 0.304624L8.20185 0.130553L7.77628 0H7.25399L6.98318 0.0652765L6.73171 0.174071L6.2868 0.478694L5.91926 0.870354L5.68713 1.2185L5.47435 1.63191L5.39697 1.8495L5.3196 1.9583L5.24222 1.93654L5.28091 1.78422L5.26156 1.67543L5.1455 1.5884L4.95206 1.63191L4.85534 1.74071L4.77796 1.93654L4.79731 2.24116L4.87468 2.41523L4.9714 2.52403L5.06812 2.5893L5.28091 2.65458L5.49369 2.63282L5.72582 2.52403L5.89992 2.37171L6.07401 2.15413L6.48024 1.50136L6.82843 1.15322L7.02187 1.04442L7.33137 0.957389L7.69891 1.00091L7.95038 1.15322L8.10513 1.32729L8.24054 1.65367V1.98005L8.20185 2.13237L7.98907 2.52403L7.73759 2.80689L6.69302 3.63373L6.15139 4.11242L5.70648 4.61287L5.455 5.00453L5.12616 4.89574L4.85534 4.85222L4.37174 4.83046L3.96552 4.87398L3.50126 4.98277L3.15307 5.11333L2.49537 5.46147L2.06981 5.76609L1.56686 6.22303L1.06392 6.81052L0.851135 7.11514L0.58032 7.59383ZM11.8772 14.2956L12.0126 14.6002L12.0513 14.7743L12.3802 15.6446L12.8251 16.6455L13.4441 17.777L14.005 18.6473L14.3726 19.1478V19.2131L13.947 18.9955L12.9024 18.1904L12.3221 17.8858L11.8385 17.7552L11.7031 17.5376L11.6064 17.2983L11.4903 16.8413L11.4516 16.1233L11.4903 15.6881L11.6064 15.0571L11.7225 14.6655L11.8772 14.2956ZM14.1405 14.2956H14.1791L14.4113 14.6437L14.8562 15.1877L15.5332 15.7969L16.1909 16.2103L16.9453 16.515L17.3902 16.602H17.7771L18.2414 16.4714L18.5509 16.4497L18.9378 16.5585L19.1119 16.6673L18.9958 16.4062L18.8604 16.2539L18.7056 16.1451L18.3574 16.0145L17.5257 15.9057L16.8293 15.7099L16.2876 15.4705L15.5719 15.0354L15.6106 15.0136L15.9975 15.1442L16.5585 15.2312L18.0866 15.2094L18.3961 15.2529L18.8991 15.427L19.4214 15.7534L19.7115 16.0145L20.021 16.4062L20.2725 16.8849L20.4272 17.4071L20.4659 17.7117V18.1251L20.4272 18.3862L20.2725 18.8867L20.0791 19.2348L19.7502 19.6047L19.5181 19.7788L19.286 19.9093L18.7637 20.0616H18.2027L17.7384 19.9529L17.4096 19.8223L17.0614 19.6265L16.7325 19.3871L16.2876 18.9737L15.8621 18.4733L15.3978 17.7987L14.9722 17.0589L14.5854 16.2103L14.45 15.8187L14.2372 15.0136L14.1405 14.2956ZM9.38183 13.8821L9.40118 13.9257L9.26577 14.2956L9.11102 14.883L8.97561 15.6664L8.93692 16.1886L8.95627 16.9501L9.03364 17.4723L9.20774 18.1034L9.43987 18.6038L9.74937 19.0825L9.69134 19.3871V19.8441L9.8074 20.214L9.92346 20.4098L10.233 20.6709L10.4264 20.7362H10.7359L10.8907 20.6709L11.0261 20.5403L11.0841 20.4316L11.0648 20.1487L11.1228 20.0834L11.471 19.9529L11.7998 19.9746L12.0706 20.1052L12.2834 20.3228L12.3608 20.4751L12.4188 20.6709L12.4382 20.932L12.5156 20.6709V20.1922L12.4188 19.8005L12.2641 19.4959L12.032 19.2131L11.6838 18.9955L11.529 18.952L11.1615 18.9737L10.9294 19.0825L10.7166 19.3001L10.6392 19.4306L10.5812 19.6265V19.9529L10.6585 20.1269L10.8713 20.301V20.4098L10.7553 20.5186L10.4651 20.5403L10.349 20.4968L10.1749 20.3663L10.0008 20.1052L9.92346 19.7788V19.5177L9.9815 19.2348L10.1749 18.8214L10.4844 18.4733L10.6585 18.3427L10.9874 18.1686L11.2969 18.0816L11.6064 18.0598L11.9159 18.1034L12.3028 18.2339L12.5929 18.3862L12.9605 18.6908L13.1926 18.952L13.4054 19.3001L13.5795 19.7135L13.6762 20.214L13.6569 20.7797L13.5795 21.1496L13.3087 21.7588L13.1733 21.9547L12.8057 22.3681L12.651 22.4986L12.1867 22.8033L11.7225 22.9991L11.1034 23.1296H10.4071L9.71068 22.9773L9.38183 22.8468L8.93692 22.6074L8.62742 22.3898L8.31791 22.107L7.89235 21.6065L7.54416 21.019L7.29268 20.3663L7.15727 19.67L7.13793 18.8214L7.27334 17.8422L7.42809 17.2765L7.69891 16.5802L8.29857 15.427L8.72414 14.7525L9.38183 13.8821ZM7.25399 13.3817L7.11859 13.5993L6.51892 14.3608L5.53238 15.4488L4.836 16.0363L4.33305 16.3191L4.00421 16.4279L3.73339 16.4714L3.36585 16.4497L3.11438 16.3626L2.86291 16.1886L2.65013 15.9492L2.47603 15.6011L2.39865 15.2965V14.8178L2.43734 14.6219L2.61144 14.165L2.76619 13.9257L2.97897 13.7081L3.46257 13.9692L3.94617 14.1432L4.56518 14.2303L4.9714 14.2085L5.49369 14.1215L6.01598 13.9692L6.7704 13.6428L7.21531 13.3599L7.25399 13.3817ZM16.868 9.26927L16.8873 9.29103L16.7325 9.68268L16.6552 10.1179V10.4878L16.6939 10.7706L16.8099 11.1623L16.926 11.3799L16.8873 11.5757L16.7519 11.8151L16.6165 11.9674L16.3457 12.1632L16.0942 12.2502L15.804 12.2937L15.4172 12.272L15.0109 12.1414L14.7401 11.9674L14.508 11.6845L14.3919 11.3581L14.4113 11.01L14.5854 10.6183L14.8562 10.3137L15.1077 10.1179L15.4945 9.90027L16.423 9.50861L16.868 9.26927ZM12.3415 7.5068H12.6123L12.9411 7.63735L13.2119 7.92022L13.328 8.15956L13.3667 8.33364V8.63826L13.3087 8.85585L13.2119 9.05168L12.9411 9.33454L12.6316 9.4651H12.3028L11.9739 9.31278L11.7031 9.00816L11.6257 8.83409L11.5677 8.57298L11.6064 8.20308L11.7611 7.8767L12.0513 7.61559L12.3415 7.5068ZM12.4382 7.98549L12.2447 8.07253L12.1093 8.22484L12.0513 8.50771L12.09 8.68178L12.2061 8.85585L12.3415 8.94288L12.5929 8.96464L12.7283 8.89937L12.8444 8.79057L12.9218 8.63826L12.9411 8.42067L12.8831 8.22484L12.7283 8.05077L12.5542 7.98549H12.4382Z" fill-rule="evenodd" clip-rule="evenodd" fill="white"/>
</g>
</svg>

```

## README.md
# Otto motion

Use Node 22 or 24. From the motion directory run

```sh
npm install --ignore-scripts
npm run assets
npm run check
npm run studio
```

For the exact locked dependencies use `bun install --frozen-lockfile --ignore-scripts` instead of the npm install line. The first render downloads the Remotion browser. Inter and JetBrains Mono load through @remotion/google-fonts. Use a network connection for first use. All controls and graphs are React, SVG and CSS. The mark is the Flutter app's vector asset. The videos use fictional session and repository data.

## Product reference

The Windows launcher, title bar, sidebar, Stack and DAG views were checked in the running Flutter build. The amber segmented control and cyan selection follow that build. Connected editors actions were checked in its accessibility tree. Rebase canvas, slicing rules and Quick HUD use the Flutter widget implementations. The local sign-in, animated LOC meters, secret interception, agent diagram and stack confirmation are explanatory illustrations. These clips show a condensed workflow and do not reproduce every screen or prompt.

## Editing

Edit titles, labels, agent names, example commits, hexadecimal colors and whole scene seconds in src/story.json or via Studio props. Re-run npm run assets after changing copy or timing. This overwrites bed.wav, tick.wav, captions.json and Otto.srt in public. For custom props use a complete copy of the story and run node scripts/assets.mjs my-story.json and pass --props=my-story.json to the render. Keep labels compact. The four cards account for 240 LOC of a 400 LOC working tree. The last 160 remain in Changes. Use the clip duration property for 6–8 second loops. The posters below use frame 170 of 210. For other durations use duration × 30 − 40.

The 30 fps scene starts are 0, 150, 420, 720, 990, 1260 and 1500. The outgoing scene supplies the ten frames for each overlapping fade. Launchscene reviewed the plan. The timeline and all rendering run independently in Remotion.

## Deliverables

```sh
npx remotion render OttoLaunch out/OttoLaunch.mp4 --crf=16
npx remotion render OttoLaunch4K out/OttoLaunch4K.mp4 --crf=16
npx remotion render OttoVertical out/OttoVertical.mp4 --crf=16
npx remotion render OttoLaunch out/OttoCaptioned.mp4 --props=captions.json --crf=16
npx remotion render Onboard01 out/Onboard01.webm --codec=vp9 --image-format=png --pixel-format=yuva420p --crf=20
npx remotion render Onboard01 out/Onboard01.mp4 --props=opaque.json --crf=16
npx remotion still Onboard01 out/Onboard01.png --frame=170 --image-format=png
npx remotion render Onboard02 out/Onboard02.webm --codec=vp9 --image-format=png --pixel-format=yuva420p --crf=20
npx remotion render Onboard02 out/Onboard02.mp4 --props=opaque.json --crf=16
npx remotion still Onboard02 out/Onboard02.png --frame=170 --image-format=png
npx remotion render Onboard03 out/Onboard03.webm --codec=vp9 --image-format=png --pixel-format=yuva420p --crf=20
npx remotion render Onboard03 out/Onboard03.mp4 --props=opaque.json --crf=16
npx remotion still Onboard03 out/Onboard03.png --frame=170 --image-format=png
npx remotion render Onboard04 out/Onboard04.webm --codec=vp9 --image-format=png --pixel-format=yuva420p --crf=20
npx remotion render Onboard04 out/Onboard04.mp4 --props=opaque.json --crf=16
npx remotion still Onboard04 out/Onboard04.png --frame=170 --image-format=png
npx remotion render Onboard05 out/Onboard05.webm --codec=vp9 --image-format=png --pixel-format=yuva420p --crf=20
npx remotion render Onboard05 out/Onboard05.mp4 --props=opaque.json --crf=16
npx remotion still Onboard05 out/Onboard05.png --frame=170 --image-format=png
```

Use public/Otto.srt as a separate subtitle track. The burnIn setting replaces editorial headlines with timed subtitles to avoid repeating them. The film has no dialogue. The sound placeholders are original synthesized PCM audio, available for royalty-free use with the film. Replace public/bed.wav with a track matching the full duration and public/tick.wav with a transient under 230 ms. Set audio to false for a silent version.

For reduced motion show the matching PNG instead of mounting the video. In Flutter use MediaQuery.disableAnimationsOf(context). On the web check matchMedia('(prefers-reduced-motion: reduce)') on load and on changes. Use WebM on players that decode VP9 alpha and MP4 on a #141414 matte elsewhere.

For conversion with a full FFmpeg build including libvpx and libx264, replace the clip number as needed.

```sh
ffmpeg -c:v libvpx-vp9 -i out/Onboard01.webm -f lavfi -i color=c=0x141414:s=1280x720:r=30 -filter_complex "[1:v][0:v]overlay=shortest=1:format=auto,format=yuv420p" -c:v libx264 -crf 16 -movflags +faststart out/Onboard01.mp4
```

## Batch rendering and verification

Use `node scripts/render.mjs` for the five transparent clips, three films, posters and review frames. It skips existing movies. To rerender a changed composition, move its previous movie outside out first. Individual IDs are accepted, along with the optional argument `stills`. Use `node scripts/fallbacks.mjs` to regenerate all five MP4 fallbacks from the transparent WebMs. Use `node scripts/verify.mjs` for dimensions, duration, frame rate, audio, alpha and decoded loop seam checks. Set FFMPEG_PATH and FFPROBE_PATH if the binaries are outside PATH. Run `node scripts/book.mjs` to regenerate the full source listing.

## Polish checklist

- Confirm 1,740 frames for each launch master and 210 frames per default clip.
- Check the eased cursor and ripple at the HUD push action and the card reorder.
- Confirm Inter and JetBrains Mono load before inspecting line wraps.
- Check cyan selection, amber Stack/DAG switch and readable diff backgrounds.
- Compare frames 209 and 0 over a light and dark matte. Check the one-second hold before the return.

## Three refinements

1. Give each commit tick a different note from the ambient chord.
2. Carry the selected branch name through the cut into the HUD.
3. Time the last disappearing dependency line to the first stroke of the logo.

