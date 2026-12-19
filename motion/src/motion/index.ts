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
