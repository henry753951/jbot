const STORAGE_KEY = "jbot.accessToken";
const FRAGMENT_KEY = "token";

/**
 * The hub's access token for this page. A `#token=…` fragment, as in the
 * dashboard URL the hub prints, wins: it is stored and removed from the
 * address bar, so it is not left on screen or in bookmarks. Browsers never
 * send the fragment to the server. Otherwise the token stored earlier; empty
 * when there is none.
 */
export function takeAccessToken(location: Location, history: History, storage: Storage): string {
  const fragment = new URLSearchParams(location.hash.slice(1));
  const token = fragment.get(FRAGMENT_KEY);
  if (token === null) return storage.getItem(STORAGE_KEY) ?? "";
  storeAccessToken(storage, token);
  fragment.delete(FRAGMENT_KEY);
  const hash = fragment.size > 0 ? `#${fragment.toString()}` : "";
  history.replaceState(history.state, "", `${location.pathname}${location.search}${hash}`);
  return token;
}

export function storeAccessToken(storage: Storage, token: string): void {
  storage.setItem(STORAGE_KEY, token);
}
