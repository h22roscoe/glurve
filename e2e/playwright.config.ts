import { defineConfig, devices } from "@playwright/test";

const port = Number(process.env.GLURVE_PORT ?? 1234);

export default defineConfig({
  testDir: "./tests",
  // Each test plays a whole game, which takes a while.
  timeout: 90_000,
  fullyParallel: false,
  workers: 1,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? "github" : "list",
  use: {
    baseURL: `http://localhost:${port}`,
    trace: "retain-on-failure",
  },
  projects: [{ name: "firefox", use: { ...devices["Desktop Firefox"] } }],
  // Start the game server (from the repo root) unless one is already running.
  webServer: {
    command: "gleam run",
    cwd: "..",
    url: `http://localhost:${port}`,
    reuseExistingServer: !process.env.CI,
    timeout: 120_000,
    stdout: "ignore",
    stderr: "pipe",
  },
});
