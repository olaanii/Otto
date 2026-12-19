import type { CSSProperties, ReactNode } from "react";
import { Img, staticFile } from "remotion";
import {
  Search,
  Plus,
  Files,
  Layers,
  ChevronLeft,
  ChevronRight,
  Laptop,
  Ellipsis,
  Menu,
  Terminal,
  Settings2,
  GitBranch,
  Check,
  PanelLeft,
  ArrowLeft,
  ArrowRight,
  Minus,
  Square,
  X,
  ChevronDown,
} from "lucide-react";
import { ramp } from "../motion";
import { mono, type Design } from "../theme";
export const abs = (left = 0, top = 0): CSSProperties => ({
  position: "absolute",
  left,
  top,
});
export const row: CSSProperties = {
  display: "flex",
  alignItems: "center",
  gap: 16,
};
export const center: CSSProperties = { ...row, justifyContent: "center" };
export const box = (
  background: string,
  borderColor: string,
): CSSProperties => ({
  background,
  border: "1.5px solid " + borderColor,
  borderRadius: 16,
});
export const logo = (size: number) => (
  <Img src={staticFile("otto.svg")} style={{ width: size, height: size }} />
);
export const panel = (c: Design["colors"]): CSSProperties => ({
  ...box(c.window, c.line),
  width: 900,
  height: 540,
  position: "relative",
  overflow: "hidden",
  boxShadow: "0 20px 50px #0004",
});
export function Window({
  children,
  colors: c,
  active,
}: {
  children: ReactNode;
  colors: Design["colors"];
  active: number;
}) {
  const names = [
    "New",
    "Search",
    "Working changes",
    "Commit stack",
    "Checks",
    "Review & publish",
    "Sync & recovery",
    "Connected editors",
    "More",
  ];
  const icons = [
    Plus,
    Search,
    Files,
    Layers,
    Check,
    ChevronRight,
    ChevronLeft,
    Laptop,
    Ellipsis,
  ];
  return (
    <div
      style={{
        ...box(c.light, c.line),
        overflow: "hidden",
        boxShadow: "0 24px 64px #0005",
      }}
    >
      <div
        style={{
          ...row,
          height: 43,
          padding: "0 16px",
          gap: 20,
          color: c.muted,
        }}
      >
        {logo(27)}
        <Menu size={17} />
        <PanelLeft size={17} />
        <ChevronLeft size={18} />
        <ChevronRight size={18} />
        <div
          style={{
            ...row,
            ...box(c.panel, c.panel),
            borderRadius: 7,
            gap: 10,
            paddingRight: 12,
          }}
        >
          <span
            style={{
              ...center,
              padding: "5px 12px",
              background: c.line,
              borderRadius: 5,
            }}
          >
            <Layers size={15} color={c.ink} />
          </span>
          <Terminal size={15} />
        </div>
        <Terminal style={{ marginLeft: "auto" }} size={17} />
        <Minus size={17} />
        <Square size={14} />
        <X size={17} />
      </div>
      <div style={{ ...row, gap: 0 }}>
        <div
          style={{
            width: 248,
            height: 540,
            padding: "7px 9px",
            fontSize: 16,
            color: c.muted,
            borderRight: "1px solid " + c.line,
          }}
        >
          {names.map((text, i) => {
            const Icon = icons[i];
            const on = i === active;
            return (
              <div
                key={text}
                style={{
                  ...row,
                  height: 36,
                  gap: 13,
                  paddingLeft: 13,
                  borderLeft: "2px solid " + (on ? c.accent : "transparent"),
                  background: on ? "#253239" : "transparent",
                  borderRadius: 6,
                  color: on ? c.ink : c.muted,
                  fontWeight: on ? 600 : 400,
                }}
              >
                <Icon size={16} color={on ? c.accent : c.muted} />
                {text}
              </div>
            );
          })}
          <div
            style={{
              borderTop: "1px solid " + c.line,
              margin: "8px 0",
              paddingTop: 9,
            }}
          >
            <div
              style={{
                ...row,
                background: "#253239",
                fontSize: 14,
                padding: "8px 9px",
                borderRadius: 7,
              }}
            >
              <ChevronRight size={14} />
              Recent sessions<span style={{ marginLeft: "auto" }}>1</span>
            </div>
          </div>
          <div style={{ fontSize: 13, paddingLeft: 10 }}>Today</div>
          <div style={{ margin: "12px 10px", color: c.ink }}>
            Live grouping · 12:30
            <div style={{ fontSize: 13, color: c.muted, marginTop: 5 }}>
              sessions · main
            </div>
          </div>
          <div
            style={{
              ...row,
              padding: "12px 10px",
              borderTop: "1px solid " + c.line,
              fontSize: 14,
            }}
          >
            <span
              style={{
                ...center,
                width: 24,
                height: 24,
                borderRadius: 20,
                background: c.line,
              }}
            >
              {logo(16)}
            </span>
            Local daemon
            <Settings2 size={16} style={{ marginLeft: "auto" }} />
          </div>
        </div>
        {children}
      </div>
    </div>
  );
}

export function Pointer({
  x,
  y,
  f,
  at,
  color,
}: {
  x: number;
  y: number;
  f: number;
  at: number;
  color: string;
}) {
  const p = ramp(f, at - 32, 32),
    q = ramp(f, at, 17);
  return (
    <div
      style={{
        ...abs(
          x + 150 * (1 - p),
          y + 88 * (1 - p) - 42 * Math.sin(p * Math.PI),
        ),
        opacity: ramp(f, at - 32, 8) * (1 - ramp(f, at + 48, 10)),
        zIndex: 10,
      }}
    >
      <div
        style={{
          ...abs(-34, -34),
          width: 68,
          height: 68,
          borderRadius: 50,
          border: "3px solid " + color,
          opacity: 1 - q,
          transform: "scale(" + q + ")",
        }}
      />
      <svg width="39" height="47" viewBox="0 0 39 47">
        <path
          d="M3 3L33 26 19 28 11 40Z"
          fill="white"
          stroke="#141414"
          strokeWidth="3"
          strokeLinejoin="round"
        />
      </svg>
    </div>
  );
}
const lines = [
  'import { Session } from "./session"',
  "const ttl = 3600",
  "const ttl = 900",
  "export async function refresh(id: string) {",
  "  const user = cache.get(id)",
  "  const session = await store.read(id)",
  "  if (!session) return null",
  "  const token = await renew(session)",
  "  return store.save(id, token)",
  "}",
  'describe("session", () => {',
  '  it("renews expired tokens", async () => {',
  "    const before = await signIn()",
  "    clock.advance(ttl)",
  "    expect(cache.size).toBe(0)",
  "    const after = await refresh(before.id)",
  "    expect(after).toBeDefined()",
  "  })",
  "})",
];
export function Diff({
  colors: c,
  offset = 0,
  count = 10,
  plain = false,
}: Pick<Design, "colors"> & {
  offset?: number;
  count?: number;
  plain?: boolean;
}) {
  return (
    <div
      style={{
        fontFamily: mono,
        fontSize: 22,
        lineHeight: "39px",
        whiteSpace: "pre",
      }}
    >
      {Array.from({ length: count }, (_, i) => {
        const j = (i + offset) % lines.length,
          del = [1, 4, 14].includes(j),
          changed = !plain && (del || [2, 5, 6, 7, 8, 15, 16].includes(j));
        return (
          <div
            key={i}
            style={{
              ...row,
              height: 39,
              background: changed ? (del ? c.remove : c.add) : "",
              color: changed ? c.ink : c.muted,
            }}
          >
            <span style={{ width: 67, textAlign: "right", opacity: 0.6 }}>
              {101 + offset + i}
            </span>
            <span style={{ width: 20, color: del ? c.error : c.success }}>
              {changed ? (del ? "−" : "+") : ""}
            </span>
            {lines[j]}
          </div>
        );
      })}
    </div>
  );
}
export const ok = (c: Design["colors"]) => (
  <Check size={26} color={c.success} />
);
