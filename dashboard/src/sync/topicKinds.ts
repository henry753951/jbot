import type { topics } from "../gen/topics";

type Topics = typeof topics;

/**
 * Registry keys of the `command` topics. The generated registry types every
 * topic's kind as `TopicKind`, so this list lifts the kind to the type level;
 * a test keeps it equal to the registry.
 */
export const COMMAND_TOPIC_KEYS = [
  "calibrationCancel",
  "calibrationStart",
  "controlEstop",
  "controlSetMode",
] as const satisfies readonly (keyof Topics)[];

type CommandKey = (typeof COMMAND_TOPIC_KEYS)[number];

/** A topic that is called and answered with one Reply. */
export type CommandTopic = Topics[CommandKey];

/** A `state` or `stream` topic, carried in Publish frames. */
export type PublishTopic = Topics[Exclude<keyof Topics, CommandKey>];
