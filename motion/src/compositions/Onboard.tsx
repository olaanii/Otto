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
