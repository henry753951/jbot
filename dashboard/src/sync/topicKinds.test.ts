import { describe, expect, it } from "vitest";

import { topics } from "../gen/topics";
import { COMMAND_TOPIC_KEYS } from "./topicKinds";

describe("COMMAND_TOPIC_KEYS", () => {
  it("lists exactly the command topics of the generated registry", () => {
    const commandKeys = Object.entries(topics)
      .filter(([, topic]) => topic.kind === "command")
      .map(([key]) => key);

    expect([...COMMAND_TOPIC_KEYS].sort()).toEqual(commandKeys.sort());
  });
});
