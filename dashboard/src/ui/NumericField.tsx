import { NumberInput } from "@astryxdesign/core/NumberInput";

interface NumericFieldProps {
  label: string;
  /** Undefined while the value is not known yet. */
  value: number | undefined;
  onCommit: (value: number) => void;
  units?: string;
  step: number;
  min?: number;
  max?: number;
  fractionDigits: number;
  /** When set, the field is disabled and this explains why. */
  disabledMessage?: string | undefined;
  /** Shown under the label: what the value does, in a few words. */
  description?: string;
  /** Feedback on the last commit or a caution about the current value. */
  status?: FieldStatus | undefined;
}

export interface FieldStatus {
  type: "success" | "warning" | "error";
  message: string;
}

/** A labelled number that commits on blur or Enter and shows a fixed precision. */
export function NumericField({
  label,
  value,
  onCommit,
  units,
  step,
  min,
  max,
  fractionDigits,
  disabledMessage,
  description,
  status,
}: NumericFieldProps) {
  return (
    <NumberInput
      label={label}
      value={value}
      onChange={onCommit}
      units={units}
      step={step}
      min={min}
      max={max}
      isIntegerOnly={fractionDigits === 0}
      formatValue={(committed) => committed.toFixed(fractionDigits)}
      isDisabled={disabledMessage !== undefined}
      disabledMessage={disabledMessage}
      placeholder="—"
      description={description}
      status={status}
      statusVariant="detached"
      width="100%"
    />
  );
}
