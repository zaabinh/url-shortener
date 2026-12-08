import { expect, test } from '@playwright/test';

test.use({ isMobile: true, hasTouch: true, deviceScaleFactor: 2 });
test.describe.configure({ mode: 'default' });

for (const width of [320, 360, 375, 390, 414, 568, 768, 844, 1024]) {
    test(`form and long links fit a ${width}px viewport`, async ({ page }) => {
        await page.setViewportSize({ width, height: 844 });
        await page.route('**/api/session', (route) => route.fulfill({ status: 204 }));
        await page.route('**/api/urls**', (route) => route.fulfill({ json: [{
            short_code: 'a'.repeat(32),
            short_path: `/u/${'b'.repeat(32)}/${'a'.repeat(32)}`,
            original_url: `https://example.com/${'long-path'.repeat(45)}`,
            expires_at: '2099-12-31T23:59:00Z', click_count: 123456789,
        }] }));
        await page.goto('/');
        await expect(page.getByRole('button', { name: 'Refresh', exact: true })).toBeEnabled();
        await page.getByLabel('Expiration date and time').fill('2099-12-31T23:59');
        await page.getByLabel('Custom public short code (optional)').fill('a'.repeat(32));
        await expect(page.getByLabel('Expiration date and time')).toHaveValue('2099-12-31T23:59');
        await page.getByRole('button', { name: 'Delete', exact: true }).click();
        await expect(page.getByRole('button', { name: 'Yes', exact: true })).toBeVisible();
        const overflow = await page.evaluate(() => {
            const problems = [];
            const form = document.querySelector('.url-form').getBoundingClientRect();
            for (const el of document.querySelectorAll('.url-form input, .url-control, .expiration-presets, .recent-url-item, .recent-url-actions, .delete-confirmation')) {
                const box = el.getBoundingClientRect();
                if (box.left < -1 || box.right > innerWidth + 1) problems.push(`${el.className || el.id}: viewport`);
                if (el.matches('.url-form input') && (box.left < form.left - 1 || box.right > form.right + 1)) {
                    problems.push(`${el.id}: form border`);
                }
            }
            const date = document.querySelector('#expired-at');
            if (date.scrollWidth > date.clientWidth + 1) problems.push('date content overflow');
            if (document.documentElement.scrollWidth > innerWidth + 1) problems.push('page horizontal overflow');
            return problems;
        });
        expect(overflow).toEqual([]);
        if (width === 390) await page.screenshot({ path: test.info().outputPath('mobile.png'), fullPage: true });
    });
}
