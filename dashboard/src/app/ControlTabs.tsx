import { StatusDot } from "@astryxdesign/core/StatusDot";
import { useWheelResponse } from "../ui/useWheelResponse";
import { lazy, Suspense } from "react";
import { Spinner } from "@astryxdesign/core/Spinner";
import { Tab, TabList } from "@astryxdesign/core/TabList";

import { DrivePanel } from "../features/drive/DrivePanel";

const CalibrationPanel = lazy(() =>
  import("../features/calibration/CalibrationPanel").then(({ CalibrationPanel }) => ({
    default: CalibrationPanel,
  })),
);
const ParametersPanel = lazy(() =>
  import("../features/parameters/ParametersPanel").then(({ ParametersPanel }) => ({
    default: ParametersPanel,
  })),
);

const TABS = [
  { value: "drive", label: "Drive", Panel: DrivePanel },
  { value: "calibration", label: "Calibrate", Panel: CalibrationPanel },
  { value: "parameters", label: "Parameters", Panel: ParametersPanel },
] as const;

export type ControlTab = (typeof TABS)[number]["value"];

interface ControlTabListProps {
  selected: ControlTab;
  onSelect: (tab: ControlTab) => void;
  panelId: string;
}

export function ControlTabList({ selected, onSelect, panelId }: ControlTabListProps) {
  const check = useWheelResponse()?.sample.checkCalibration;
  return (
    <TabList
      role="tablist"
      value={selected}
      onChange={(value) => {
        const tab = TABS.find((candidate) => candidate.value === value);
        if (tab !== undefined) onSelect(tab.value);
      }}
      layout="fill"
      size="lg"
    >
      {TABS.map(({ value, label }) => (
        <Tab
          key={value}
          value={value}
          label={label}
          panelId={panelId}
          endContent={
            value === "calibration" && check ? (
              <StatusDot
                variant="warning"
                label="Check wheel grip and phone mount"
                tooltip="Check wheel grip and phone mount"
              />
            ) : undefined
          }
        />
      ))}
    </TabList>
  );
}

/**
 * Only the selected panel is mounted, so leaving Drive unmounts it and stops
 * any drive in progress.
 */
export function ControlTabPanel({ selected, id }: { selected: ControlTab; id: string }) {
  const { label, Panel } = TABS.find((tab) => tab.value === selected) ?? TABS[0];
  return (
    <div id={id} role="tabpanel" aria-label={label}>
      <Suspense fallback={<Spinner aria-label="Loading controls" />}>
        <div className="panel-arrival">
          <Panel />
        </div>
      </Suspense>
    </div>
  );
}
