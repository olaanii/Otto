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
