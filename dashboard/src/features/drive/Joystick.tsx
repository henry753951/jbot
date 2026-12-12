import { useEffect, useEffectEvent, useRef } from "react";
import type { KeyboardEvent, PointerEvent } from "react";

import { driveKeyFor, keysStick, pointerStick } from "./stick";
import type { DriveKey, Stick } from "./stick";
import styles from "./Joystick.module.css";

interface JoystickProps {
  /** Null while nothing holds the stick. */
  value: Stick | null;
  onChange: (stick: Stick | null) => void;
  isDisabled: boolean;
}

/**
 * A hold-to-drive pad: drag with any pointer, or focus it and hold WASD or the
 * arrow keys. Keys only count while the pad has focus, so typing elsewhere
 * never drives, and anything that takes focus away lets go of the stick.
 */
export function Joystick({ value, onChange, isDisabled }: JoystickProps) {
  const pointerId = useRef<number | null>(null);
  const keys = useRef(new Set<DriveKey>());

  function keyStickOrNull(): Stick | null {
    return keys.current.size > 0 ? keysStick(keys.current) : null;
  }

  function release() {
    pointerId.current = null;
    keys.current.clear();
    onChange(null);
  }

  function handlePointer(event: PointerEvent<HTMLDivElement>) {
    const pad = event.currentTarget.getBoundingClientRect();
    const radius = pad.width / 2;
    onChange(
      pointerStick(event.clientX - pad.left - radius, event.clientY - pad.top - radius, radius),
    );
  }

  function handlePointerEnd(event: PointerEvent<HTMLDivElement>) {
    if (event.pointerId !== pointerId.current) return;
    pointerId.current = null;
    onChange(keyStickOrNull());
  }

  function handleKey(event: KeyboardEvent<HTMLDivElement>, isDown: boolean) {
    const key = driveKeyFor(event.code);
    if (key === undefined || isDisabled) return;
    event.preventDefault();
    if (isDown) keys.current.add(key);
    else keys.current.delete(key);
    if (pointerId.current === null) onChange(keyStickOrNull());
  }

  const releaseStick = useEffectEvent(release);
  useEffect(() => {
    const handleBlur = () => releaseStick();
    const handleVisibility = () => {
      if (document.hidden) releaseStick();
    };
    window.addEventListener("blur", handleBlur);
    document.addEventListener("visibilitychange", handleVisibility);
    return () => {
      window.removeEventListener("blur", handleBlur);
      document.removeEventListener("visibilitychange", handleVisibility);
    };
  }, []);

  const knob = value ?? { x: 0, y: 0 };
  return (
    <div
      className={styles.pad}
      role="application"
      aria-roledescription="drive pad"
      aria-label="Drive pad. Hold and drag, or hold W A S D or the arrow keys while it has focus."
      aria-disabled={isDisabled}
      tabIndex={isDisabled ? -1 : 0}
      data-active={value !== null}
      onPointerDown={(event) => {
        if (isDisabled || pointerId.current !== null) return;
        event.currentTarget.setPointerCapture(event.pointerId);
        event.currentTarget.focus();
        pointerId.current = event.pointerId;
        handlePointer(event);
      }}
      onPointerMove={(event) => {
        if (event.pointerId === pointerId.current) handlePointer(event);
      }}
      onPointerUp={handlePointerEnd}
      onPointerCancel={handlePointerEnd}
      onLostPointerCapture={handlePointerEnd}
      onKeyDown={(event) => {
        if (!event.repeat) handleKey(event, true);
        else if (driveKeyFor(event.code) !== undefined) event.preventDefault();
      }}
      onKeyUp={(event) => handleKey(event, false)}
      onBlur={release}
      onContextMenu={(event) => event.preventDefault()}
    >
      <div
        className={styles.knob}
        style={{ translate: `${String(knob.x * 75)}% ${String(-knob.y * 75)}%` }}
      />
    </div>
  );
}
