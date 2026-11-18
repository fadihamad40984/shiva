import { expect, test } from "@playwright/test";

/**
 * Critical public + access-control flows. Assumes the database has the default
 * migrations applied; enabled locales are read from the page itself.
 */

test("root redirects to the admin-configured default language", async ({ page }) => {
  const res = await page.goto("/");
  expect(res?.status()).toBe(200);
  expect(page.url()).toMatch(/\/(en|ar|ru)$/);
});

for (const [locale, dir] of [["en", "ltr"], ["ar", "rtl"]] as const) {
  test(`homepage renders in ${locale} with dir=${dir}`, async ({ page }) => {
    await page.goto(`/${locale}`);
    await expect(page.locator("html")).toHaveAttribute("lang", locale);
    await expect(page.locator("html")).toHaveAttribute("dir", dir);
    await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
    // Technical content (terminal) stays LTR inside RTL pages.
    const term = page.locator("section.ltr-island").first();
    if (await term.count()) await expect(term).toHaveAttribute("dir", "ltr");
    // No horizontal overflow.
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    expect(overflow).toBeLessThanOrEqual(1);
    await page.screenshot({ path: `test-results/home-${locale}-${test.info().project.name}.png`, fullPage: true });
  });
}

test("terminal runs only allowlisted commands", async ({ page }) => {
  await page.goto("/en");
  const input = page.getByLabel(/terminal command/i);
  test.skip(!(await input.count()), "terminal disabled in hero block");
  await input.fill("rm -rf /");
  await input.press("Enter");
  await expect(page.getByText(/command not found/i)).toBeVisible();
  await input.fill("help");
  await input.press("Enter");
  await expect(page.getByText(/Available:/)).toBeVisible();
});

test("language switcher keeps the current page", async ({ page, isMobile }) => {
  await page.goto("/en/arsenal");
  const select = page.getByLabel(/language/i);
  test.skip(isMobile || (await select.locator("option").count()) < 2, "single language");
  await select.selectOption("ar");
  await expect(page).toHaveURL(/\/ar\/arsenal$/);
});

test("unauthenticated admin access redirects to login (Workflow I)", async ({ page }) => {
  await page.goto("/admin/dashboard");
  await expect(page).toHaveURL(/\/admin\/login\?next=%2Fadmin%2Fdashboard/);
  await expect(page.getByRole("heading", { name: "Sign in" })).toBeVisible();
});

test("admin pages are not indexable", async ({ request }) => {
  const res = await request.get("/admin/login");
  expect(res.headers()["x-robots-tag"]).toContain("noindex");
});

test("security headers are present", async ({ request }) => {
  const h = (await request.get("/en")).headers();
  expect(h["content-security-policy"]).toContain("frame-ancestors 'none'");
  expect(h["x-content-type-options"]).toBe("nosniff");
  expect(h["x-powered-by"]).toBeUndefined();
});
