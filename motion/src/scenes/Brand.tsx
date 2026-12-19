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
