import { loadFont as inter } from "@remotion/google-fonts/Inter";
import { loadFont as jet } from "@remotion/google-fonts/JetBrainsMono";
import { z } from "zod";
import story from "./story.json";
export const sans = inter("normal", {
  weights: ["400", "500", "600"],
  subsets: ["latin"],
}).fontFamily;
export const mono = jet("normal", {
  weights: ["400"],
  subsets: ["latin"],
}).fontFamily;
function fields<T extends Record<string, string>>(o: T, field: z.ZodString) {
  return z.object(
    Object.fromEntries(Object.keys(o).map((k) => [k, field])) as {
      [K in keyof T]: z.ZodString;
    },
  );
}
const words = z.string().min(1);
const common = z.object({
  colors: fields(story.colors, z.string().regex(/^#[0-9a-f]{6}$/i)),
  labels: fields(story.labels, words),
  commits: z.array(words).length(4),
  agents: z.array(words).length(5),
});
export const launch = common.extend({
  titles: z.array(words).length(7),
  cta: words,
  seconds: z.array(z.number().int().min(4).max(15)).length(7),
  audio: z.boolean(),
  burnIn: z.boolean(),
});
export const onboard = common.extend({
  duration: z.number().int().min(6).max(8),
  transparent: z.boolean(),
});
export type Design = z.infer<typeof common>;
export type Film = z.infer<typeof launch>;
export type Loop = z.infer<typeof onboard>;
export type Shot = Design & { f: number };
export const defaults = launch.parse(story);
export const clips = onboard.parse({
  ...story,
  duration: 7,
  transparent: true,
});
