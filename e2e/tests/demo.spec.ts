import { expect, test, type Page } from "@playwright/test";
import { newPlayer, roomHeading, roomItem } from "./helpers";

// Not a test: plays a longer two-player game so the recorded video makes a
// decent demo GIF for the README. Run with:
//   RECORD_VIDEO=1 DEMO=1 npx playwright test demo
test.skip(!process.env.DEMO, "set DEMO=1 to record the demo");

// Each player turns in the opposite direction, swapping every so often, so
// both trails curl around the board instead of running straight into a wall.
// Stops when the round is over.
async function weave(page: Page, first: "ArrowLeft" | "ArrowRight", ms: number) {
  const other = first === "ArrowLeft" ? "ArrowRight" : "ArrowLeft";
  const until = Date.now() + ms;
  const roundOver = page.locator("#game-svg text", { hasText: /wins round|win round|Nobody wins/ });
  for (let i = 0; Date.now() < until && (await roundOver.count()) === 0; i++) {
    const key = i % 2 === 0 ? first : other;
    await page.keyboard.down(key);
    await page.waitForTimeout(600 + (i % 3) * 150);
    await page.keyboard.up(key);
    await page.waitForTimeout(500);
  }
}

test("demo game", async ({ browser }) => {
  test.setTimeout(120_000);
  const room = `Demo ${Date.now() % 1000}`;
  const host = await newPlayer(browser);
  const guest = await newPlayer(browser);

  await host.locator("#room-name").fill(room);
  await host.getByRole("button", { name: "Create Room" }).click();
  await expect(roomHeading(host, room)).toBeVisible();
  await roomItem(guest, room).getByRole("button", { name: "Join" }).click();
  await expect(roomHeading(guest, room)).toBeVisible();
  await expect(host.locator(".room-header")).toContainText("2 of");
  // Colours that are easy to tell apart.
  for (const [page, colour] of [[host, "Pink"], [guest, "Blue"]] as const) {
    await page.locator(".avatar--mine").click();
    await page.locator(".picker-swatch button", { hasText: colour }).click();
  }
  for (const page of [host, guest]) {
    await page.getByRole("button", { name: "Ready", exact: true }).click();
  }
  for (const page of [host, guest]) {
    await expect(page.locator("#game-svg")).toBeVisible({ timeout: 15_000 });
    await page.locator("#game-svg").focus();
  }
  await host.waitForTimeout(3_200);
  await Promise.all([weave(host, "ArrowLeft", 10_000), weave(guest, "ArrowRight", 10_000)]);
  await expect(host.locator("#game-svg text", { hasText: /wins round|win round|Nobody wins/ }))
    .toBeVisible({ timeout: 60_000 });
  // Then back to the room, to show the scores before the next round.
  await expect(host.getByRole("heading", { name: "After round 1" }))
    .toBeVisible({ timeout: 15_000 });
  await host.waitForTimeout(3_000);
  for (const page of [host, guest]) await page.context().close();
  // Name the host's video so it is easy to find for the GIF.
  await host.video()?.saveAs("test-results/demo-host.webm");
});
