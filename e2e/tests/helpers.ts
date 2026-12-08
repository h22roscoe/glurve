import { expect, type Browser, type Page } from "@playwright/test";

// Set RECORD_VIDEO=1 to save a video of each player's screen in test-results/.

const viewport = { width: 1280, height: 800 };

export async function newPlayer(browser: Browser): Promise<Page> {
  const context = await browser.newContext({
    viewport,
    ...(process.env.RECORD_VIDEO
      ? { recordVideo: { dir: "test-results/videos", size: viewport } }
      : {}),
  });
  const page = await context.newPage();
  await page.goto("/");
  // The lobby is a Lustre server component; wait for it to connect and render.
  await expect(page.getByPlaceholder("Search rooms…")).toBeVisible();
  return page;
}

export function roomItem(page: Page, room: string) {
  return page.locator(".item").filter({
    has: page.getByRole("heading", { name: room, exact: true }),
  });
}

// Once you're in a room, its name heads the room screen.
export function roomHeading(page: Page, room: string) {
  return page.getByRole("heading", { name: room, level: 1, exact: true });
}
