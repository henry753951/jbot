import { describe, expect, it } from "vitest";

import { storeAccessToken, takeAccessToken } from "./accessToken";

function page(href: string) {
  const location = new URL(href) as unknown as Location;
  const replaced: string[] = [];
  const history = {
    state: null,
    replaceState: (_state: unknown, _unused: string, url: string) => replaced.push(url),
  } as unknown as History;
  const items = new Map<string, string>();
  const storage = {
    getItem: (key: string) => items.get(key) ?? null,
    setItem: (key: string, value: string) => items.set(key, value),
  } as unknown as Storage;
  return { location, history, storage, replaced };
}

describe("takeAccessToken", () => {
  it("takes the token from the fragment, stores it and strips it from the address bar", () => {
    const { location, history, storage, replaced } = page("http://hub.test:8765/?x=1#token=s3cret");

    expect(takeAccessToken(location, history, storage)).toBe("s3cret");
    expect(replaced).toEqual(["/?x=1"]);

    const later = page("http://hub.test:8765/");
    expect(takeAccessToken(later.location, later.history, storage)).toBe("s3cret");
    expect(later.replaced).toEqual([]);
  });

  it("keeps other fragment parameters", () => {
    const { location, history, storage, replaced } = page(
      "http://hub.test/#token=s3cret&tab=drive",
    );

    takeAccessToken(location, history, storage);

    expect(replaced).toEqual(["/#tab=drive"]);
  });

  it("falls back to the stored token, and to none", () => {
    const { location, history, storage } = page("http://hub.test/");
    expect(takeAccessToken(location, history, storage)).toBe("");

    storeAccessToken(storage, "typed");
    expect(takeAccessToken(location, history, storage)).toBe("typed");
  });
});
