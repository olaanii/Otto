import {
  FileLock2,
  ShieldCheck,
  Terminal,
  Pin,
  X,
  Zap,
  Upload,
} from "lucide-react";
import { mono, type Shot } from "../theme";
import { ramp, reveal } from "../motion";
import {
  abs,
  row,
  center,
  box,
  panel,
  Diff,
  Pointer,
  ok,
  logo,
} from "../ui/Kit";

export function Guard({ colors: c, labels: l, f, commits }: Shot) {
  const p = ramp(f, 16, 38),
    stop = ramp(f, 76, 18),
    move = ramp(f, 46, 33) - ramp(f, 79, 16) * 0.22;
  const message = commits[1].slice(
    0,
    Math.floor(Math.min(1, Math.max(0, (f - 96) / 48)) * commits[1].length),
  );
  return (
    <div style={{ ...panel(c), padding: 36 }}>
      <div style={{ ...row, fontSize: 27 }}>
        <ShieldCheck color={c.accent} size={32} />
        {l.limits}
      </div>
      <div style={{ ...row, marginTop: 17, color: c.muted, fontSize: 19 }}>
        Line limit
        <span style={{ marginLeft: "auto", marginRight: 30 }}>File limit</span>
      </div>
      <div style={{ ...row, marginTop: 4, fontFamily: mono, fontSize: 23 }}>
        <div
          style={{ width: 440, height: 7, borderRadius: 6, background: c.line }}
        >
          <div
            style={{
              position: "relative",
              background: c.accent,
              width: (0.3 + 0.5 * p) * 440,
              height: 7,
              borderRadius: 6,
            }}
          >
            <div
              style={{
                ...abs((0.3 + 0.5 * p) * 440 - 11, -8),
                borderRadius: 20,
                width: 23,
                height: 23,
                background: c.ink,
              }}
            />
          </div>
        </div>
        <span>{Math.round(30 + 50 * p)} LOC</span>
        <span
          style={{
            marginLeft: "auto",
            ...box(c.panel, c.line),
            padding: "10px 19px",
          }}
        >
          3 files
        </span>
      </div>
      <div style={{ ...abs(35, 200), color: c.muted, fontSize: 20 }}>
        {l.changes}
      </div>
      <div
        style={{
          ...abs(646, 198),
          width: 214,
          height: 129,
          borderLeft: "2px dashed " + (stop > 0.1 ? c.warning : c.line),
          ...center,
          color: c.muted,
        }}
      >
        Staging
      </div>
      <div
        style={{
          ...abs(35 + 400 * move, 244),
          ...row,
          ...box(c.card, stop > 0.1 ? c.warning : c.line),
          padding: 18,
          width: 202,
          fontFamily: mono,
        }}
      >
        <FileLock2 color={stop > 0.1 ? c.warning : c.muted} />
        .env
      </div>
      <div
        style={{
          ...abs(36, 265),
          ...reveal(f, 79),
          color: c.warning,
          fontSize: 21,
        }}
      >
        {l.blocked}
      </div>
      <div style={{ ...abs(36, 365), fontSize: 20, color: c.muted }}>
        {l.message}
      </div>
      <div
        style={{
          ...abs(36, 402),
          ...row,
          ...box(c.panel, c.line),
          padding: 20,
          fontFamily: mono,
          width: 824,
          height: 80,
          fontSize: 25,
        }}
      >
        {message}
        <span style={{ marginLeft: "auto" }}>{f >= 144 ? ok(c) : ""}</span>
      </div>
    </div>
  );
}
export function Connect({ colors: c, labels: l, agents, f }: Shot) {
  const waiting = f >= 55 && f < 108,
    done = f >= 108;
  return (
    <div
      style={{
        ...panel(c),
        background: c.panel,
        height: 322,
        padding: 42,
        borderRadius: 24,
      }}
    >
      <div style={{ ...row, fontSize: 38, fontWeight: 600 }}>
        {agents[3]}
        <div
          style={{
            ...row,
            ...reveal(f, 14),
            marginLeft: "auto",
            color: c.muted,
            fontSize: 22,
            fontWeight: 400,
          }}
        >
          <Terminal />
          {l.detected}
        </div>
      </div>
      <div
        style={{
          ...row,
          marginTop: 15,
          fontSize: 26,
          color: done ? c.success : c.muted,
        }}
      >
        {done ? l.connected : waiting ? "Awaiting approval" : "Not connected"}
      </div>
      <div
        style={{
          ...row,
          height: 70,
          fontFamily: mono,
          fontSize: 22,
          color: c.muted,
        }}
      >
        {waiting ? (
          <>{l.signIn} · codex login</>
        ) : done ? (
          <>
            <Terminal color={c.success} size={22} />
            session.ts
          </>
        ) : null}
      </div>
      <div
        style={{
          ...row,
          gap: 55,
          fontSize: 24,
          fontWeight: 500,
          marginTop: 28,
          color: c.accent,
        }}
      >
        <span>View local projects</span>
        <span>
          {done ? "Manage connection" : waiting ? "Check again" : "Connect"}
        </span>
      </div>
      <Pointer x={377} y={257} f={f} at={54} color={c.accent} />
    </div>
  );
}
export function Hud({ colors: c, labels: l, f }: Shot) {
  const open = ramp(f, 34, 16) - ramp(f, 106, 10),
    done = ramp(f, 116, 20);
  return (
    <div style={panel(c)}>
      <div style={{ opacity: 0.44 - open * 0.28 }}>
        <div
          style={{
            ...row,
            padding: 21,
            background: c.panel,
            fontFamily: mono,
            fontSize: 21,
          }}
        >
          session.ts
        </div>
        <Diff colors={c} count={13} plain />
      </div>
      <div style={{ ...abs(0, 61), ...center, width: 900 }}>
        {["Ctrl", "Shift", "K"].map((key, i) => (
          <div
            key={key}
            style={{
              ...reveal(f, i * 6),
              ...box(f > 20 + 5 * i && f < 43 ? c.accent : c.panel, c.line),
              color: f > 20 + 5 * i && f < 43 ? c.window : c.ink,
              padding: "10px 23px",
              fontSize: 24,
            }}
          >
            {key}
          </div>
        ))}
      </div>
      <div
        style={{
          ...abs(104, 157),
          ...box(c.panel, c.line),
          width: 690,
          padding: 20,
          opacity: open,
          transform: "translateY(" + 16 * (1 - open) + "px)",
          boxShadow: "0 22px 55px #0007",
        }}
      >
        <div
          style={{
            ...row,
            paddingBottom: 15,
            borderBottom: "1px solid " + c.line,
            fontSize: 22,
            fontWeight: 600,
          }}
        >
          <Zap color={c.warning} size={21} />
          Otto Quick HUD
          <Pin style={{ marginLeft: "auto" }} size={20} />
          <X size={22} />
        </div>
        <div
          style={{ ...row, padding: "17px 0", fontSize: 19, color: c.muted }}
        >
          Sessions
          <span style={{ fontFamily: mono, marginLeft: "auto" }}>
            Branch: auth/session
          </span>
        </div>
        <div
          style={{
            ...row,
            ...box(c.window, c.line),
            padding: 15,
            fontSize: 21,
            borderRadius: 8,
          }}
        >
          feat<span style={{ color: c.muted }}>(scope)</span>
          <span style={{ color: c.muted }}>Commit summary…</span>
          <span style={{ marginLeft: "auto", color: c.muted }}>Commit</span>
        </div>
        <div
          style={{
            ...row,
            ...box(c.card, f > 74 ? c.accent : c.line),
            marginTop: 20,
            width: "fit-content",
            marginLeft: "auto",
            fontSize: 21,
            padding: "12px 16px",
            borderRadius: 9,
          }}
        >
          <Upload size={22} />
          {l.command}
        </div>
      </div>
      <Pointer f={f} at={97} x={665} y={386} color={c.accent} />
      <div
        style={{
          ...abs(140, 158),
          ...box(c.panel, c.line),
          padding: 32,
          width: 620,
          opacity: done,
        }}
      >
        <div style={row}>
          {logo(33)}
          {l.updated}
          <span style={{ marginLeft: "auto" }}>{ok(c)}</span>
        </div>
        <div style={{ ...row, marginTop: 25, gap: 0 }}>
          {[41, 42, 43, 44].map((n, i) => (
            <div key={n} style={{ ...row, ...reveal(f, 115 + 6 * i), gap: 0 }}>
              <div
                style={{
                  ...box(c.card, c.line),
                  padding: 14,
                  fontFamily: mono,
                  color: c.accent,
                }}
              >
                #{n}
              </div>
              {i < 3 && (
                <div style={{ height: 2, width: 53, background: c.accent }} />
              )}
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
