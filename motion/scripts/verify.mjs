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
