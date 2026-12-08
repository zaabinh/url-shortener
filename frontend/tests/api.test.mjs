import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';

async function loadApi(tag) {
    const source = await readFile(new URL('../lib/api.js', import.meta.url), 'utf8');
    return import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}#${tag}`);
}

test('create and list retain scoped paths and reject unsafe response paths', async () => {
    const originalFetch = globalThis.fetch;
    const previousBase = process.env.NEXT_PUBLIC_API_BASE_URL;
    process.env.NEXT_PUBLIC_API_BASE_URL = 'https://short.example';
    const api = await loadApi('scoped-paths');
    const path = `/u/${'a'.repeat(32)}/shared`;
    try {
        globalThis.fetch = async (url, options) => {
            if (url.endsWith('/api/session')) return new Response(null, { status: 204 });
            const row = { short_code: 'shared', short_path: path };
            return new Response(JSON.stringify(options.method === 'POST' ? row : [row]));
        };
        assert.equal(await api.shortenUrl('https://example.com', new Date(Date.now() + 3600000).toISOString()), `https://short.example${path}`);
        assert.equal((await api.listUrls())[0].short_url, `https://short.example${path}`);
        assert.equal(api.getShortUrl('shared', '/Alias123'), 'https://short.example/Alias123');
        for (const unsafe of ['//evil.example/shared', 'https://evil.example/shared', '/u/../shared', '/u/' + 'b'.repeat(32) + '/different', `${path}?next=evil`]) {
            assert.throws(() => api.getShortUrl('shared', unsafe), /invalid short URL path/);
        }
    } finally {
        globalThis.fetch = originalFetch;
        if (previousBase === undefined) delete process.env.NEXT_PUBLIC_API_BASE_URL;
        else process.env.NEXT_PUBLIC_API_BASE_URL = previousBase;
    }
});

test('concurrent list and create share cookie initialization; delete sends the same credentials', async () => {
    const originalFetch = globalThis.fetch;
    const api = await loadApi('shared-session');
    let release;
    const bootstrap = new Promise((resolve) => { release = resolve; });
    const calls = [];
    globalThis.fetch = async (url, options) => {
        calls.push(url);
        assert.equal(options.credentials, 'include');
        if (url.endsWith('/api/session')) {
            assert.equal(options.method, 'POST');
            await bootstrap;
            return new Response(null, { status: 204 });
        }
        if (options.method === 'DELETE') return new Response(null, { status: 204 });
        return new Response(JSON.stringify(options.method === 'POST' ? { short_code: 'owned' } : []));
    };
    const previousWindow = globalThis.window;
    globalThis.window = { location: { origin: 'https://short.example' } };
    try {
        const listing = api.listUrls();
        const creating = api.shortenUrl('https://example.com', new Date(Date.now() + 3_600_000).toISOString());
        assert.equal(calls.length, 1);
        release();
        await Promise.all([listing, creating]);
        await api.deleteUrl('owned');
        assert.equal(calls.filter((url) => url.endsWith('/api/session')).length, 1);
        assert.equal(calls.length, 4);
    } finally {
        release();
        globalThis.fetch = originalFetch;
        globalThis.window = previousWindow;
    }
});

test('failed bootstrap can retry and a lost cookie gives an actionable create error', async () => {
    const originalFetch = globalThis.fetch;
    const api = await loadApi('retry-session');
    let attempts = 0;
    globalThis.fetch = async (url) => {
        if (url.endsWith('/api/session')) {
            attempts += 1;
            return new Response(null, { status: attempts === 1 ? 503 : 204 });
        }
        return new Response(null, { status: 401 });
    };
    try {
        await assert.rejects(api.listUrls(), /could not load URLs/i);
        const expiresAt = new Date(Date.now() + 3_600_000).toISOString();
        await assert.rejects(api.shortenUrl('https://example.com', expiresAt), /allow cookies/i);
        await assert.rejects(api.shortenUrl('https://example.com', expiresAt), /allow cookies/i);
        assert.equal(attempts, 3);
    } finally {
        globalThis.fetch = originalFetch;
    }
});

test('create and list use the API redirect path and backend expiration field', async () => {
    const previousBase = process.env.NEXT_PUBLIC_API_BASE_URL;
    const originalFetch = globalThis.fetch;
    process.env.NEXT_PUBLIC_API_BASE_URL = 'https://short.example';
    try {
        const api = await loadApi('automatic');
        const expiresAt = new Date(Date.now() + 3_600_000).toISOString();
        globalThis.fetch = async (url, options) => {
            assert.equal(options.credentials, 'include');
            if (url.endsWith('/api/session')) return new Response(null, { status: 204 });
            assert.equal(url, 'https://short.example/api/urls');
            assert.equal(options.method, 'POST');
            assert.deepEqual(JSON.parse(options.body), {
                original_url: 'https://example.com', expires_at: expiresAt,
            });
            return new Response(JSON.stringify({ short_code: 'abc123' }), { status: 201 });
        };
        assert.equal(await api.shortenUrl('https://example.com', expiresAt), 'https://short.example/abc123');
        globalThis.fetch = async (url, options) => {
            assert.equal(options.credentials, 'include');
            assert.equal(url, 'https://short.example/api/urls?limit=32&offset=0');
            return new Response(JSON.stringify([{ short_code: 'abc123', expires_at: expiresAt }]));
        };
        const [url] = await api.listUrls();
        assert.equal(url.short_url, 'https://short.example/abc123');
        assert.equal(url.expires_at, expiresAt);
        assert.throws(() => api.getShortUrl(undefined), /invalid short code/);
        assert.equal(api.getShortUrl('a/b'), 'https://short.example/a%2Fb');
    } finally {
        globalThis.fetch = originalFetch;
        if (previousBase === undefined) delete process.env.NEXT_PUBLIC_API_BASE_URL;
        else process.env.NEXT_PUBLIC_API_BASE_URL = previousBase;
    }
});

test('custom short codes are trimmed and blank codes are omitted', async () => {
    const previousBase = process.env.NEXT_PUBLIC_API_BASE_URL;
    const originalFetch = globalThis.fetch;
    process.env.NEXT_PUBLIC_API_BASE_URL = 'https://short.example';
    try {
        const api = await loadApi('custom');
        const expiresAt = new Date(Date.now() + 3_600_000).toISOString();
        const bodies = [];
        globalThis.fetch = async (_url, options) => {
            if (_url.endsWith('/api/session')) return new Response(null, { status: 204 });
            bodies.push(JSON.parse(options.body));
            return new Response(JSON.stringify({
                short_code: bodies.length === 1 ? 'myCode' : 'generated',
            }), { status: 201 });
        };

        assert.equal(
            await api.shortenUrl('https://example.com', expiresAt, '  myCode  '),
            'https://short.example/myCode',
        );
        await api.shortenUrl('https://example.com', expiresAt, '   ');
        assert.equal(bodies[0].short_code, 'myCode');
        assert.equal(Object.hasOwn(bodies[1], 'short_code'), false);
    } finally {
        globalThis.fetch = originalFetch;
        if (previousBase === undefined) delete process.env.NEXT_PUBLIC_API_BASE_URL;
        else process.env.NEXT_PUBLIC_API_BASE_URL = previousBase;
    }
});

test('custom short-code conflicts return a safe actionable message', async () => {
    const previousBase = process.env.NEXT_PUBLIC_API_BASE_URL;
    const originalFetch = globalThis.fetch;
    process.env.NEXT_PUBLIC_API_BASE_URL = 'https://short.example';
    try {
        const api = await loadApi('conflict');
        const expiresAt = new Date(Date.now() + 3_600_000).toISOString();
        globalThis.fetch = async (url) => url.endsWith('/api/session') ? new Response(null, { status: 204 }) : new Response(JSON.stringify({
            detail: 'internal database details',
        }), { status: 409 });
        await assert.rejects(
            api.shortenUrl('https://example.com', expiresAt, 'taken'),
            /conflict prevented this short URL from being created/i,
        );
    } finally {
        globalThis.fetch = originalFetch;
        if (previousBase === undefined) delete process.env.NEXT_PUBLIC_API_BASE_URL;
        else process.env.NEXT_PUBLIC_API_BASE_URL = previousBase;
    }
});
