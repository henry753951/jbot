import { Tab, TabList } from "@astryxdesign/core/TabList";

import { CalibrationPanel } from "../features/calibration/CalibrationPanel";
import { DrivePanel } from "../features/drive/DrivePanel";
import { ParametersPanel } from "../features/parameters/ParametersPanel";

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
  return (
    <TabList
      role="tablist"
      value={selected}
      onChange={(value) => {
        const tab = TABS.find((candidate) => candidate.value === value);
        if (tab !== undefined) onSelect(tab.value);
      }}
      layout="fill"
      hasDivider
    >
      {TABS.map(({ value, label }) => (
        <Tab key={value} value={value} label={label} panelId={panelId} />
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
      <Panel />
    </div>
  );
}
