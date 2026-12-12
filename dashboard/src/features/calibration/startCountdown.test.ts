import { describe, expect, it } from "vitest";

import { formatCountdown, secondsUntil } from "./startCountdown";

describe("secondsUntil", () => {
  it("rounds a partial second up so zero means the time has come", () => {
    expect(secondsUntil(10_000, 4_000)).toBe(6);
    expect(secondsUntil(10_000, 9_999)).toBe(1);
    expect(secondsUntil(10_000, 10_000)).toBe(0);
  });

  it("stays at zero once the start time has passed", () => {
    expect(secondsUntil(10_000, 12_500)).toBe(0);
  });
});

describe("formatCountdown", () => {
  it("shows minutes and zero-padded seconds", () => {
    expect(formatCountdown(90)).toBe("1:30");
    expect(formatCountdown(5)).toBe("0:05");
    expect(formatCountdown(0)).toBe("0:00");
    expect(formatCountdown(3_600)).toBe("60:00");
  });
});
