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
