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
