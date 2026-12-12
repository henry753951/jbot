import { readdirSync } from "node:fs";

import js from "@eslint/js";
import { createTypeScriptImportResolver } from "eslint-import-resolver-typescript";
import importX from "eslint-plugin-import-x";
import reactHooks from "eslint-plugin-react-hooks";
import { defineConfig, globalIgnores } from "eslint/config";
import globals from "globals";
import tseslint from "typescript-eslint";

const SYNC = "./src/sync";
const UI = "./src/ui";
const SCENE = "./src/scene";
const FEATURES = "./src/features";
const APP = "./src/app";
const WIRE_TYPES = "./src/gen/proto/jbot/v1/sync_pb.ts";

const features = readdirSync(FEATURES, { withFileTypes: true })
  .filter((entry) => entry.isDirectory())
  .map((entry) => entry.name);

const boundaries = [
  {
    target: SYNC,
    from: [UI, SCENE, FEATURES, APP],
    message: "sync/ is the networking layer and depends only on gen/.",
  },
  {
    target: SCENE,
    from: [SYNC, UI, FEATURES, APP],
    message: "scene/ only renders what it is given; data comes from the feature.",
  },
  {
    target: UI,
    from: [FEATURES, APP],
    message: "ui/ is shared; move what it needs out of features/ and app/.",
  },
  ...features.map((feature) => ({
    target: `${FEATURES}/${feature}`,
    from: [FEATURES, APP],
    except: [`./${feature}`],
    message: "Features never import each other or app/; share through ui/, scene/ or sync/.",
  })),
  {
    target: [UI, SCENE, FEATURES, APP],
    from: WIRE_TYPES,
    message: "Wire frames are private to sync/; use useTopic and usePublish.",
  },
];

const NETWORK_MESSAGE = "Only sync/ talks to the network.";

export default defineConfig([
  globalIgnores(["dist", "src/gen", "src/astryx-themes.ts"]),
  js.configs.recommended,
  {
    files: ["*.js"],
    languageOptions: { globals: globals.node },
  },
  {
    files: ["**/*.{ts,tsx}"],
    extends: [
      tseslint.configs.strictTypeChecked,
      tseslint.configs.stylisticTypeChecked,
      reactHooks.configs.flat.recommended,
    ],
    languageOptions: {
      globals: globals.browser,
      parserOptions: { projectService: true, tsconfigRootDir: import.meta.dirname },
    },
    plugins: { "import-x": importX },
    settings: {
      "import-x/resolver-next": [createTypeScriptImportResolver()],
    },
    rules: {
      "@typescript-eslint/no-confusing-void-expression": ["error", { ignoreArrowShorthand: true }],
      "import-x/no-restricted-paths": ["error", { zones: boundaries }],
    },
  },
  {
    files: ["src/**/*.{ts,tsx}"],
    ignores: ["src/sync/**"],
    rules: {
      "no-restricted-globals": ["error", { name: "WebSocket", message: NETWORK_MESSAGE }],
      "no-restricted-properties": [
        "error",
        { object: "window", property: "WebSocket", message: NETWORK_MESSAGE },
        { object: "globalThis", property: "WebSocket", message: NETWORK_MESSAGE },
      ],
    },
  },
]);
