import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import "./global.css";
import { App } from "./App";
import { SyncClient, SyncProvider, sameOriginSyncUrl, takeAccessToken } from "../sync";

const root = document.getElementById("root");
if (root === null) throw new Error("index.html is missing #root");

const client = new SyncClient({
  url: sameOriginSyncUrl(window.location),
  clientName: "dashboard",
  accessToken: takeAccessToken(window.location, window.history, window.localStorage),
});
client.connect();
// Opening the printed link in a tab already on the dashboard changes only the fragment.
window.addEventListener("hashchange", () => {
  client.setAccessToken(takeAccessToken(window.location, window.history, window.localStorage));
});

createRoot(root).render(
  <StrictMode>
    <SyncProvider client={client}>
      <App />
    </SyncProvider>
  </StrictMode>,
);
