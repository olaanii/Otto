import {
  GitCommitHorizontal,
  GitPullRequest,
  GripVertical,
  FileCode2,
} from "lucide-react";
import { mono, type Shot } from "../theme";
import { ramp, settle, reveal } from "../motion";
import { abs, row, box, panel, Diff, Pointer } from "../ui/Kit";
const sizes = [68, 74, 52, 46];
export function Slice({ f, colors: c, commits, labels }: Shot) {
  const total = sizes.reduce(
    (a, n, i) => a + Math.round(n * ramp(f, 58 + i * 7, 30)),
    0,
  );
  return (
    <div style={panel(c)}>
      <div style={{ ...row, margin: "24px 32px", height: 40 }}>
        {f < 57 ? (
          labels.changes
        ) : (
          <div style={{ fontWeight: 600 }}>
            Stack
            <div style={{ fontSize: 16, fontWeight: 400, color: c.muted }}>
              sessions / main
            </div>
          </div>
        )}
        <span
          style={{
            marginLeft: "auto",
            fontFamily: mono,
            color: c.muted,
            fontSize: 21,
          }}
        >
          {400 - total} LOC remaining
        </span>
        <span
          style={{
            ...row,
            gap: 0,
            fontSize: 17,
            ...box(c.window, c.line),
            borderRadius: 30,
            overflow: "hidden",
          }}
        >
          <span
            style={{
              background: "#ffc332",
              color: c.ground,
              padding: "8px 15px",
            }}
          >
            Stack
          </span>
          <span style={{ padding: "8px 15px" }}>DAG</span>
        </span>
      </div>
      {commits.map((title, i) => {
        const a = 36 + i * 7,
          p = settle(f, a),
          q = ramp(f, a + 22, 30);
        return (
          <div
            key={i}
            style={{
              ...abs(20 * p, 84 + i * (78 + 31 * p)),
              width: 898 - 40 * p,
              height: 78 + 20 * p,
              overflow: "hidden",
              borderRadius: 13 * p,
              background: c.card,
            }}
          >
            <div style={{ opacity: 1 - ramp(f, a, 14) }}>
              <Diff colors={c} offset={i * 2 + 1} count={2} />
            </div>
            <div
              style={{
                ...abs(),
                ...row,
                width: "100%",
                height: "100%",
                padding: 23,
                opacity: p,
                border: "1px solid " + (i === 0 ? "#426575" : c.line),
                borderRadius: 13,
              }}
            >
              <div style={{ fontSize: 24, fontWeight: 600 }}>
                {title}
                <div
                  style={{
                    fontFamily: mono,
                    fontSize: 18,
                    fontWeight: 400,
                    color: c.muted,
                    marginTop: 6,
                  }}
                >
                  {branches[i]}
                </div>
              </div>
              <div
                style={{
                  marginLeft: "auto",
                  width: 190,
                  fontFamily: mono,
                  fontSize: 19,
                }}
              >
                {Math.round(sizes[i] * q)} / 80 LOC
                <div
                  style={{
                    height: 5,
                    background: c.line,
                    borderRadius: 5,
                    marginTop: 10,
                  }}
                >
                  <div
                    style={{
                      width: ((sizes[i] * q) / 80) * 100 + "%",
                      height: 5,
                      background: c.accent,
                      borderRadius: 5,
                    }}
                  />
                </div>
              </div>
            </div>
          </div>
        );
      })}
      <div
        style={{ opacity: 1 - ramp(f, 34, 9), ...abs(0, 396), width: "100%" }}
      >
        <Diff colors={c} offset={9} count={4} />
      </div>
    </div>
  );
}
const branches = [
  "otto/atomic-1-feat",
  "otto/atomic-2-fix",
  "otto/atomic-3-test",
  "otto/atomic-4-docs",
];
function Graph({ f, colors: c, commits }: Shot) {
  const points = [
    [24, 187],
    [324, 108],
    [624, 108],
    [324, 325],
  ];
  return (
    <div style={panel(c)}>
      <div style={{ ...row, margin: "15px 26px" }}>
        <div style={{ fontWeight: 600 }}>
          Stack
          <div style={{ fontSize: 16, color: c.muted, fontWeight: 400 }}>
            sessions / main
          </div>
        </div>
        <div
          style={{
            ...row,
            gap: 0,
            fontSize: 17,
            ...box(c.window, c.line),
            borderRadius: 30,
            overflow: "hidden",
            marginLeft: "auto",
          }}
        >
          <span style={{ padding: "8px 15px" }}>Stack</span>
          <span
            style={{
              background: "#ffc332",
              color: c.ground,
              padding: "8px 15px",
            }}
          >
            DAG
          </span>
        </div>
      </div>
      <div
        style={{
          ...abs(24, 434),
          ...box(c.window, c.line),
          padding: "12px 18px",
          fontSize: 17,
          fontWeight: 600,
          borderRadius: 6,
        }}
      >
        Split selected changes
      </div>
      <svg style={abs()} width={900} height={540}>
        {[
          "M274 269 C302 269 296 190 324 190",
          "M574 190 H624",
          "M274 269 C307 269 291 407 324 407",
        ].map((d, i) => (
          <path
            key={d}
            d={d}
            stroke="#63747b"
            strokeWidth={3}
            fill="none"
            pathLength={1}
            strokeDasharray="1"
            strokeDashoffset={1 - ramp(f, 6 + 6 * i, 22)}
          />
        ))}
      </svg>
      {points.map(([x, y], i) => (
        <div
          key={i}
          style={{
            ...abs(x, y),
            ...reveal(f, 6 * i),
            ...box(i ? c.card : c.panel, i ? c.line : "#426575"),
            padding: 16,
            width: 250,
            height: 164,
            borderRadius: 12,
          }}
        >
          {i < 3 && (
            <span style={{ ...abs(0, -28), fontSize: 16, color: c.muted }}>
              {i ? "Depends · " + (i + 1) : "Base"}
            </span>
          )}
          <div
            style={{
              height: 57,
              fontSize: 21,
              fontWeight: 500,
              lineHeight: 1.22,
            }}
          >
            {commits[i]}
          </div>
          <div style={{ fontFamily: mono, fontSize: 17, color: c.muted }}>
            {branches[i]}
          </div>
          <div
            style={{
              ...row,
              fontSize: 16,
              marginTop: 17,
              color: c.muted,
              gap: 5,
            }}
          >
            {[2, 3, 2, 1][i]} {i === 3 ? "file" : "files"} · +{sizes[i] - 6} −6
            <span
              style={{
                ...reveal(f, 21 + 5 * i),
                marginLeft: "auto",
                color: c.accent,
              }}
            >
              #{41 + i}
            </span>
          </div>
        </div>
      ))}
    </div>
  );
}
export function Stack(props: Shot) {
  const { f, colors: c, commits, labels } = props;
  const swap = ramp(f, 61, 12);
  return (
    <div style={{ position: "relative", width: 900, height: 540 }}>
      {swap < 1 && (
        <div style={{ ...abs(), opacity: 1 - swap }}>
          <Graph {...props} />
        </div>
      )}
      {swap > 0 && (
        <div style={{ ...abs(0, 16 * (1 - swap)), opacity: swap }}>
          <Order
            f={f}
            colors={c}
            commits={commits}
            labels={labels}
            agents={props.agents}
          />
        </div>
      )}
    </div>
  );
}
function Order({ f, colors: c, commits, labels }: Shot) {
  const drag = settle(f, 99),
    lift = ramp(f, 89, 13) - ramp(f, 125, 14);
  const nodes = commits.map((_, i) => {
    const p = settle(f, 7 * i + 5);
    return {
      x:
        66 +
        (1 - p) * i * 40 +
        (i === 3 ? 86 * (1 - drag) + 42 * lift : 0) +
        (i === 2 ? 86 * drag : 0),
      y: 119 + i * 109 + (i === 3 ? -109 * drag : i === 2 ? 109 * drag : 0),
    };
  });
  return (
    <div
      style={{
        ...panel(c),
        backgroundImage: "radial-gradient(" + c.line + " 1px,transparent 1px)",
        backgroundSize: "20px 20px",
      }}
    >
      <div style={{ ...row, margin: "17px 35px" }}>
        {labels.canvas}
        <span style={{ fontSize: 20, color: c.muted }}>Commit order</span>
        <span style={{ marginLeft: "auto", fontSize: 18, color: c.muted }}>
          Reset order
        </span>
        <span
          style={{
            ...box(c.accent, c.accent),
            borderRadius: 8,
            padding: "6px 16px",
            fontSize: 18,
            color: c.window,
          }}
        >
          Preview rebase
        </span>
      </div>
      <svg style={abs()} width="900" height="540">
        {nodes.map(({ x, y }, i) => {
          const from =
            i === 0
              ? { x: 66, y: 66 }
              : i === 3
                ? { x: 66, y: 119 + 109 * drag }
                : nodes[i - 1];
          const path =
            "M" +
            from.x +
            " " +
            from.y +
            " C" +
            from.x +
            " " +
            (from.y + 55) +
            " " +
            x +
            " " +
            (y - 65) +
            " " +
            x +
            " " +
            y;
          return (
            <g key={i}>
              <path
                d={path}
                stroke={c.accent}
                fill="none"
                strokeWidth={3}
                pathLength={1}
                strokeDasharray="1"
                strokeDashoffset={1 - ramp(f, 13 + 7 * i, 32)}
              />
              <circle
                cx={x}
                cy={y}
                r="9"
                fill={c.window}
                stroke={c.accent}
                strokeWidth="4"
              />
            </g>
          );
        })}
      </svg>
      {nodes.map(({ x, y }, i) => (
        <div
          key={i}
          style={{
            ...abs(x + 30, y - 43),
            ...row,
            ...box(c.card, i === 3 && lift > 0.1 ? c.accent : c.line),
            width: 660,
            height: 86,
            padding: 18,
            fontSize: 24,
            opacity: ramp(f, 7 * i),
            boxShadow: i === 3 ? "0 10px 18px #0005" : "",
          }}
        >
          <GripVertical color={c.muted} />
          <div>
            {commits[i]}
            <div
              style={{
                fontSize: 17,
                fontFamily: mono,
                color: c.muted,
                marginTop: 4,
              }}
            >
              {branches[i]}
            </div>
          </div>
          <span
            style={{
              ...row,
              ...reveal(f, 44 + i * 6),
              marginLeft: "auto",
              color: c.accent,
              fontFamily: mono,
              fontSize: 21,
            }}
          >
            <GitPullRequest size={22} />#{41 + i}
          </span>
        </div>
      ))}
      <Pointer
        f={f}
        at={92}
        x={nodes[3].x + 64}
        y={nodes[3].y + 6}
        color={c.accent}
      />
    </div>
  );
}
