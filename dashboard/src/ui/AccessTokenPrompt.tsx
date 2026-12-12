import { useState } from "react";
import { Button } from "@astryxdesign/core/Button";
import { EmptyState } from "@astryxdesign/core/EmptyState";
import { HStack } from "@astryxdesign/core/HStack";
import { TextInput } from "@astryxdesign/core/TextInput";

import { useAccessToken } from "../sync";
import styles from "./AccessTokenPrompt.module.css";

const WHERE =
  "Open the dashboard link the hub printed when it started, or paste the token from hub/var/token on the hub's machine.";

/** Asks for the hub's access token while the hub refuses the one the dashboard has. */
export function AccessTokenPrompt() {
  const { token, setToken } = useAccessToken();
  const [entered, setEntered] = useState("");
  const submit = () => {
    const trimmed = entered.trim();
    if (trimmed !== "") setToken(trimmed);
  };
  return (
    <div className={styles.prompt}>
      <EmptyState
        title="Enter access token"
        description={`${token === "" ? "This hub requires an access token." : "The hub rejected the saved access token."} ${WHERE}`}
        actions={
          <HStack gap={2} align="end">
            <TextInput
              type="password"
              label="Access token"
              value={entered}
              onChange={setEntered}
              onEnter={submit}
              autoComplete="off"
              hasAutoFocus
            />
            <Button
              label="Connect"
              variant="primary"
              onClick={submit}
              isDisabled={entered.trim() === ""}
            />
          </HStack>
        }
      />
    </div>
  );
}
