import { expect, it } from "vitest";

import { angleDelta, poseBlend } from "./motion";

it("crosses the heading seam by the short arc in both directions", () => {
  expect(angleDelta(Math.PI - 0.1, -Math.PI + 0.1)).toBeCloseTo(0.2);
  expect(angleDelta(-Math.PI + 0.1, Math.PI - 0.1)).toBeCloseTo(-0.2);
});

it("smoothing converges equally over several short frames or a single long one", () => {
  const residual = (1 - poseBlend(0.01)) * (1 - poseBlend(0.03));
  expect(residual).toBeCloseTo(1 - poseBlend(0.04));
  expect(residual).toBeLessThan(0.3);
});
