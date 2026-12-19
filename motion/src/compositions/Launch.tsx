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
