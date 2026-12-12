import { describe, expect, it } from "vitest";

import { CallError } from "../sync";
import { engageEstop, RELEASE_REASON, releaseEstop, STOP_REASON } from "./estop";
import type { StopChannels } from "./estop";

/** Records what reaches the hub, in order, and answers the e-stop call as told. */
function fakeHub(answer: () => Promise<void> = () => Promise.resolve()) {
  const sent: unknown[] = [];
  const channels: StopChannels = {
    publishDrive: (command) => {
      sent.push({ topic: "drive/command", command });
      return true;
    },
    callEstop: (request) => {
      sent.push({ topic: "control/estop", request });
      return answer();
    },
  };
  return { sent, channels };
}

describe("engageEstop", () => {
  it("zeroes the drive before latching the e-stop with a reason naming the dashboard", async () => {
    const hub = fakeHub();

    await engageEstop(hub.channels);

    expect(hub.sent).toEqual([
      { topic: "drive/command", command: { target: { case: "twist", value: {} } } },
      { topic: "control/estop", request: { engaged: true, reason: STOP_REASON } },
    ]);
    expect(STOP_REASON).toMatch(/dashboard/);
  });

  it("still zeroes the drive when the robot refuses or is not there, and reports it", async () => {
    const hub = fakeHub(() => Promise.reject(new CallError("no robot serves control/estop")));

    await expect(engageEstop(hub.channels)).rejects.toThrow("no robot serves control/estop");
    expect(hub.sent[0]).toMatchObject({ topic: "drive/command" });
  });
});

describe("releaseEstop", () => {
  it("clears the e-stop without driving, and surfaces a refusal", async () => {
    const hub = fakeHub();
    await releaseEstop(hub.channels);
    expect(hub.sent).toEqual([
      { topic: "control/estop", request: { engaged: false, reason: RELEASE_REASON } },
    ]);

    const refusing = fakeHub(() =>
      Promise.reject(new CallError("Only the dashboard or the phone")),
    );
    await expect(releaseEstop(refusing.channels)).rejects.toThrow(CallError);
  });
});
