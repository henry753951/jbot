import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { gzipSync } from "node:zlib";

// Compress the final bytes after Vite has rewritten chunk references.
for (const file of readdirSync("dist/assets")) {
  if (!/\.(js|css)$/.test(file)) continue;
  const path = "dist/assets/" + file;
  const source = readFileSync(path);
  if (source.length >= 4096) writeFileSync(path + ".gz", gzipSync(source));
}
