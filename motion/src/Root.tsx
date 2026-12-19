import { Composition } from "remotion";
import { launch, onboard, clips, defaults, type Loop } from "./theme";
import { Launch } from "./compositions/Launch";
import { Onboard } from "./compositions/Onboard";
import { sum } from "./motion";

const crops = Array.from(
  { length: 5 },
  (_, index) =>
    function Clip(settings: Loop) {
      return <Onboard settings={settings} index={index} />;
    },
);
export const Root = () => (
  <>
    {(
      [
        ["OttoLaunch", 1920, 1080],
        ["OttoLaunch4K", 3840, 2160],
        ["OttoVertical", 1080, 1920],
      ] as const
    ).map(([id, width, height]) => (
      <Composition
        key={id}
        id={id}
        component={Launch}
        schema={launch}
        defaultProps={defaults}
        fps={30}
        width={width}
        height={height}
        calculateMetadata={({ props }) => ({
          durationInFrames: sum(launch.parse(props).seconds) * 30,
        })}
      />
    ))}
    {crops.map((component, i) => (
      <Composition
        key={i}
        id={"Onboard0" + (i + 1)}
        component={component}
        schema={onboard}
        defaultProps={clips}
        fps={30}
        width={1280}
        height={720}
        calculateMetadata={({ props }) => ({
          durationInFrames: onboard.parse(props).duration * 30,
        })}
      />
    ))}
  </>
);
