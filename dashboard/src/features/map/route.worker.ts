import { solve, type PlanRequest } from "./liveRoute";
self.onmessage = (event: MessageEvent<PlanRequest>) => self.postMessage(solve(event.data));
