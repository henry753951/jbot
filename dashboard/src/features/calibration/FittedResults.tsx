import { Collapsible } from "@astryxdesign/core/Collapsible";
import { MetadataList, MetadataListItem } from "@astryxdesign/core/MetadataList";
import { Text } from "@astryxdesign/core/Text";
import { VStack } from "@astryxdesign/core/VStack";

import { topics, useTopic } from "../../sync";

function format(value: number | undefined, fractionDigits: number, suffix: string): string {
  return value === undefined ? "—" : value.toFixed(fractionDigits) + suffix;
}

/**
 * What the last successful run wrote to the drive model and phone mount
 * topics: one summary line, with the fitted numbers behind a disclosure.
 */
export function FittedResults({ message }: { message: string }) {
  const params = useTopic(topics.driveParams);
  const mount = useTopic(topics.spatialPhoneMount);
  return (
    <VStack gap={2}>
      {message !== "" && <Text type="supporting">{message}</Text>}
      <Collapsible trigger={<Text type="label">Fitted values</Text>} defaultIsOpen={false}>
        <VStack gap={4} paddingBlockStart={2}>
          <MetadataList columns={2}>
            <MetadataListItem label="Left at full duty">
              {format(params?.leftMpsPerDuty, 3, " m/s")}
            </MetadataListItem>
            <MetadataListItem label="Right at full duty">
              {format(params?.rightMpsPerDuty, 3, " m/s")}
            </MetadataListItem>
            <MetadataListItem label="Left deadband">
              {format(params?.leftDeadband, 2, "")}
            </MetadataListItem>
            <MetadataListItem label="Right deadband">
              {format(params?.rightDeadband, 2, "")}
            </MetadataListItem>
            <MetadataListItem label="Track width">
              {format(params?.trackWidthM, 3, " m")}
            </MetadataListItem>
          </MetadataList>
          <MetadataList title="Phone mount" columns={2}>
            <MetadataListItem label="Forward of centre">
              {format(mount?.forwardM, 3, " m")}
            </MetadataListItem>
            <MetadataListItem label="Left of centre">
              {format(mount?.leftM, 3, " m")}
            </MetadataListItem>
            <MetadataListItem label="Yaw">
              {format(mount === undefined ? undefined : (mount.yawRad * 180) / Math.PI, 1, "°")}
            </MetadataListItem>
          </MetadataList>
        </VStack>
      </Collapsible>
    </VStack>
  );
}
