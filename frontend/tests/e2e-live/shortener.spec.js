import { test, expect } from '@playwright/test';

test('creates a URL, redirects and deletes it', async ({ page, request }) => {
    const api = (process.env.PLAYWRIGHT_LIVE_API_URL || 'http://localhost:8000').replace(/\/$/, '');
    let code;
    const customCode = `e2e${Date.now()}`;

    try {
        await page.goto('/');
        await page.getByLabel('Paste your URL')
            .fill('https://example.com/e2e');
        await page.getByLabel('Custom public short code (optional)').fill(customCode);

        const expiration = await page.evaluate(() => {
            const date = new Date(Date.now() + 86_400_000);
            return new Date(
                date.getTime() - date.getTimezoneOffset() * 60_000
            ).toISOString().slice(0, 16);
        });

        await page.getByLabel('Expiration date and time').fill(expiration);

        const createdResponse = page.waitForResponse(response =>
            response.request().method() === 'POST'
            && new URL(response.url()).pathname === '/api/urls'
        );

        await page.getByRole('button', { name: 'Shorten it!' }).click();

        const created = await createdResponse;
        expect(created.status()).toBe(201);

        const item = await created.json();
        code = item.short_code;
        expect(code).toBe(customCode);
        const shortUrl = `${api}${item.short_path}`;
        expect(item.short_path).toBe(`/${customCode}`);
        await request.post(`${api}/api/session`);
        const duplicate = await request.post(`${api}/api/urls`, {
            data: { original_url: 'https://example.com/other', short_code: customCode },
        });
        expect(duplicate.status()).toBe(409);

        await expect(page.getByLabel('Paste your URL'))
            .toHaveValue(shortUrl);

        const redirect = await request.get(shortUrl, {
            maxRedirects: 0,
        });

        expect(redirect.status()).toBe(302);
        expect(redirect.headers().location)
            .toBe('https://example.com/e2e');

        expect((await request.delete(`${api}/api/urls/${code}`)).status()).toBe(404);
        const deleted = await page.request.delete(`${api}/api/urls/${code}`);
        expect(deleted.status()).toBe(204);

        const missing = await request.get(shortUrl, {
            maxRedirects: 0,
        });
        expect(missing.status()).toBe(404);
    } finally {
        if (code) {
            await page.request.delete(`${api}/api/urls/${code}`);
        }
    }
});
