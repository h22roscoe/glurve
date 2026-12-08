import { expect, test } from "@playwright/test";
import { newPlayer, roomItem } from "./helpers";

// Two players, each in their own browser context (so their own cookie and
// player id), create and join a room, ready up and play a game to the end.

const endText = /You Win!|Game Over/;

test("two players can create, join and play a game to the end", async ({
  browser,
}) => {
  // A space in the name checks it survives the trip through the game URL.
  const room = `e2e ${Date.now()}`;
  const host = await newPlayer(browser);
  const guest = await newPlayer(browser);

  await test.step("host creates a room and is put in it", async () => {
    await host.locator("#room-name").fill(room);
    await host.getByRole("button", { name: "Create Room" }).click();
    await expect(roomItem(host, room).getByText("Joined")).toBeVisible();
  });

  await test.step("guest sees the room and joins it", async () => {
    await expect(roomItem(guest, room)).toBeVisible();
    await roomItem(guest, room).getByRole("button", { name: "Join" }).click();
    await expect(roomItem(guest, room).getByText("Joined")).toBeVisible();
    await expect(roomItem(host, room)).toContainText("Players: 2/");
  });

  await test.step("both ready up and the game starts", async () => {
    for (const page of [host, guest]) {
      await page.getByRole("button", { name: "Ready", exact: true }).click();
    }
    for (const page of [host, guest]) {
      await expect(page.locator("#game-svg")).toBeVisible({ timeout: 15_000 });
    }
  });

  await test.step("players steer until the game ends", async () => {
    const svg = host.locator("#game-svg");
    await svg.focus();
    // Wait out the 3-second countdown, then weave left and right.
    await host.waitForTimeout(3_500);
    for (let i = 0; i < 6; i++) {
      const key = i % 2 === 0 ? "ArrowLeft" : "ArrowRight";
      await host.keyboard.down(key);
      await host.waitForTimeout(350);
      await host.keyboard.up(key);
      await host.waitForTimeout(250);
    }
    // With no more input both players eventually hit a wall or a trail.
    for (const page of [host, guest]) {
      await expect(page.locator("#game-svg text", { hasText: endText }))
        .toBeVisible({ timeout: 60_000 });
    }
  });

  await test.step("both players saw the same game", async () => {
    // One game runs for everyone, so both boards end up with the same trails.
    const trails = await Promise.all(
      [host, guest].map((page) =>
        page
          .locator("#game-svg polyline")
          .evaluateAll((lines) =>
            lines.map((line) => line.getAttribute("points")).sort(),
          ),
      ),
    );
    expect(trails[0].length).toBeGreaterThan(0);
    expect(trails[0]).toEqual(trails[1]);

    // Either one player won, or they crashed at the same moment.
    const results = await Promise.all(
      [host, guest].map((page) =>
        page.locator("#game-svg text", { hasText: endText }).first().textContent(),
      ),
    );
    expect(results.sort()).toEqual(
      results.includes("You Win!")
        ? ["Game Over", "You Win!"]
        : ["Game Over", "Game Over"],
    );
  });

  for (const page of [host, guest]) await page.context().close();
});
