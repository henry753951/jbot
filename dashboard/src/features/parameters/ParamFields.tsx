import { useEffect, useState } from "react";
import { Grid } from "@astryxdesign/core/Grid";

import { NumericField } from "../../ui/NumericField";
import type { FieldStatus } from "../../ui/NumericField";

export interface FieldSpec<Param extends string> {
  param: Param;
  label: string;
  units?: string;
  step: number;
  min?: number;
  max?: number;
  fractionDigits: number;
  /** Shown value per stored value, for fields edited in friendlier units than the wire's. */
  scale?: number;
  description?: string;
  /** A caution about the shown value, or undefined when it is unremarkable. */
  caution?: (shown: number) => string | undefined;
}

interface ParamFieldsProps<Param extends string> {
  fields: readonly FieldSpec<Param>[];
  /** Undefined while the message is not known yet. */
  values: Readonly<Record<Param, number>> | undefined;
  /** Returns whether the edit was sent. */
  onCommit: (param: Param, value: number) => boolean;
  columns?: 1 | 2;
}

const SAVED_MS = 2000;

/**
 * Number fields for numeric members of a message. Commits only real changes
 * and says briefly under the field whether each one was sent.
 */
export function ParamFields<Param extends string>({
  fields,
  values,
  onCommit,
  columns = 1,
}: ParamFieldsProps<Param>) {
  const [result, setResult] = useState<{ param: Param; status: FieldStatus }>();

  useEffect(() => {
    if (result?.status.type !== "success") return;
    const timer = setTimeout(() => setResult(undefined), SAVED_MS);
    return () => clearTimeout(timer);
  }, [result]);

  function commit(param: Param, value: number) {
    // The field commits again on blur after Enter; compare at float32, the
    // precision the value has once it has crossed the wire.
    if (values !== undefined && Math.fround(value) === Math.fround(values[param])) return;
    const isSent = onCommit(param, value);
    setResult({
      param,
      status: isSent
        ? { type: "success", message: "Sent to the robot" }
        : { type: "error", message: "Not sent: the hub is not connected" },
    });
  }

  return (
    <Grid columns={columns} gap={4}>
      {fields.map(({ param, scale = 1, caution, ...field }) => {
        const shown = values === undefined ? undefined : values[param] * scale;
        const warning = shown === undefined ? undefined : caution?.(shown);
        return (
          <NumericField
            key={param}
            {...field}
            value={shown}
            onCommit={(next) => commit(param, next / scale)}
            status={
              result?.param === param
                ? result.status
                : warning === undefined
                  ? undefined
                  : { type: "warning", message: warning }
            }
          />
        );
      })}
    </Grid>
  );
}
