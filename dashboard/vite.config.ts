import react from "@vitejs/plugin-react";
import { defineConfig } from "vitest/config";

const HUB_DEV_URL = "http://localhost:8765";

export default defineConfig({
  base: "./",
  plugins: [react()],
  build: {
    // The hub serves these files over the robot's LAN. The three.js chunk is
    // just under 1 MB minified and the Astryx-heavy entry chunk about 1.2 MB.
    chunkSizeWarningLimit: 1280,
  },
  server: {
    proxy: {
      "/sync": { target: HUB_DEV_URL, ws: true },
    },
  },
  test: {
    include: ["src/**/*.test.ts"],
  },
});
