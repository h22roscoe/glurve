import { expect, test, type Page } from "@playwright/test";
import { newPlayer, roomHeading, roomItem } from "./helpers";

// Two players, each in their own browser context (so their own cookie and
// player id), create and join a room, ready up and play a game to the end.

// Shown on both boards when the match ends.
const matchOver = /wins the match|You win the match!|Game over/;
// Shown when any round ends, including the last.
const roundOver = /wins round|win round|Nobody wins|wins the match|win the match|Game over/;

test("two players can create, join and play a match to the end", async ({
  browser,
}) => {
  // A match is several rounds of countdown, play and results.
  test.setTimeout(180_000);
  // A space in the name checks it survives the trip through the game URL.
  const room = `e2e ${Date.now()}`;
  const host = await newPlayer(browser);
  const guest = await newPlayer(browser);

  await test.step("host creates a room and is put in it", async () => {
    await host.locator("#room-name").fill(room);
    await host.getByRole("button", { name: "Create Room" }).click();
    await expect(roomHeading(host, room)).toBeVisible();
  });

  await test.step("guest sees the room and joins it", async () => {
    await expect(roomItem(guest, room)).toBeVisible();
    await roomItem(guest, room).getByRole("button", { name: "Join" }).click();
    await expect(roomHeading(guest, room)).toBeVisible();
    await expect(host.locator(".room-header")).toContainText("2 of");
  });

  await test.step("host sets a short match", async () => {
    await host.locator("#target-points").selectOption("2");
    await expect(guest.locator(".match-settings")).toContainText("First to 2");
  });

  await test.step("both ready up and the game starts", async () => {
    for (const page of [host, guest]) {
      await page.getByRole("button", { name: "Ready", exact: true }).click();
    }
    for (const page of [host, guest]) {
      await expect(page.locator("#game-svg")).toBeVisible({ timeout: 15_000 });
    }
  });

  await test.step("the host steers for a while", async () => {
    const svg = host.locator("#game-svg");
    await svg.focus();
    // Wait out the 3-second countdown, then weave left and right, stopping
    // if the round ends first.
    await host.waitForTimeout(3_500);
    const roundResult = host.locator("#game-svg text", { hasText: roundOver });
    for (let i = 0; i < 6 && (await roundResult.count()) === 0; i++) {
      const key = i % 2 === 0 ? "ArrowLeft" : "ArrowRight";
      await host.keyboard.down(key);
      await host.waitForTimeout(350);
      await host.keyboard.up(key);
      await host.waitForTimeout(250);
    }
  });

  await test.step("between rounds, players see the scores and ready up", async () => {
    // With no more input, players hit walls and trails round after round
    // until one of them has 2 points. Rounds can also start without us, when
    // the wait between them runs out, so follow whatever is on screen rather
    // than counting rounds.
    const matchResult = host.locator("#game-svg text", { hasText: matchOver });
    const afterRound = (page: Page) =>
      page.getByRole("heading", { name: /^After round \d+$/ });
    let timesInRoom = 0;
    const deadline = Date.now() + 150_000;
    while ((await matchResult.count()) === 0) {
      if (Date.now() > deadline) throw new Error("the match didn't end");
      if (await afterRound(host).isVisible()) {
        timesInRoom++;
        for (const page of [host, guest]) {
          await expect(afterRound(page)).toBeVisible({ timeout: 15_000 });
          await expect(page.locator(".player .score")).toHaveCount(2);
        }
        // The next round may start on its own before both clicks land.
        for (const page of [host, guest]) {
          await page
            .getByRole("button", { name: "Ready", exact: true })
            .click({ timeout: 2_000 })
            .catch(() => {});
        }
        await expect(afterRound(host)).toBeHidden({ timeout: 15_000 });
      }
      await host.waitForTimeout(100);
    }
    // One player scores at most a point a round, so 2 points take at least
    // two rounds, with the room in between.
    expect(timesInRoom).toBeGreaterThan(0);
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

    // With two players a tie can't reach the target, so someone won.
    const results = await Promise.all(
      [host, guest].map((page) =>
        page.locator("#game-svg text", { hasText: matchOver }).first().textContent(),
      ),
    );
    expect(results.filter((text) => text === "You win the match!")).toHaveLength(1);
    expect(results.filter((text) => text?.endsWith(" wins the match"))).toHaveLength(1);

    // The scoreboard shows the winner on 2 points, at the top.
    for (const page of [host, guest]) {
      await expect(page.locator(".score-row").first()).toContainText("2");
    }
  });

  await test.step("everyone goes back to the room to play again", async () => {
    for (const page of [host, guest]) {
      await expect(page.getByRole("button", { name: "Ready", exact: true }))
        .toBeVisible({ timeout: 15_000 });
      await expect(page.getByRole("heading", { name: /won the match/ })).toBeVisible();
    }
  });

  for (const page of [host, guest]) await page.context().close();
});
