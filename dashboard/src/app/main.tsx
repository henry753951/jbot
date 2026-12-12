import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import "./global.css";
import { App } from "./App";
import { SyncClient, SyncProvider, sameOriginSyncUrl } from "../sync";

const root = document.getElementById("root");
if (root === null) throw new Error("index.html is missing #root");

const client = new SyncClient({ url: sameOriginSyncUrl(window.location), clientName: "dashboard" });
client.connect();

createRoot(root).render(
  <StrictMode>
    <SyncProvider client={client}>
      <App />
    </SyncProvider>
  </StrictMode>,
);
