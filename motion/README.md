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

