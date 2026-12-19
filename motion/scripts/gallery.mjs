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
