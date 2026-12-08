'use client';

import { useRef, useState, useLayoutEffect } from 'react';
import { shortenUrl } from '../lib/api';

function toLocalDateTimeInputValue(date) {
    const localDate = new Date(date.getTime() - date.getTimezoneOffset() * 60_000);
    return localDate.toISOString().slice(0, 16);
}

function formatExpiration(dateTimeValue) {
    const date = new Date(dateTimeValue);
    return date.toLocaleString('en-US', {
        year: 'numeric',
        month: 'long',
        day: 'numeric',
        hour: 'numeric',
        minute: '2-digit',
    });
}

export default function UrlForm({ onCreated }) {
    const [ready, setReady] = useState(false);
    const [value, setValue] = useState('');
    const [expiredAt, setExpiredAt] = useState('');
    const [mode, setMode] = useState('long');
    const [busy, setBusy] = useState(false);
    const [copied, setCopied] = useState(false);
    const [status, setStatus] = useState({ message: '', error: false });
    const [dragWidth, setDragWidth] = useState(null);
    const [compactWidth, setCompactWidth] = useState(null);
    const [shortCode, setShortCode] = useState('');
    const formRef = useRef(null);
    const controlRef = useRef(null);
    const fieldSpaceRef = useRef(null);
    const measureRef = useRef(null);
    const pair = useRef(null);
    const drag = useRef(null);
    const suppressClick = useRef(false);

    function announce(message, error = false) {
        setStatus({ message, error });
    }

    function resetForm(event) {
        event.preventDefault();
        if (busy) return;
        pair.current = null;
        drag.current = null;
        suppressClick.current = false;
        setValue('');
        setExpiredAt('');
        setShortCode('');
        setMode('long');
        setCopied(false);
        setDragWidth(null);
        announce('Form reset. Enter a new URL.');
        formRef.current.querySelector('#url').focus();
    }

    async function copyShortUrl() {
        const shortUrl = pair.current?.short;
        if (!shortUrl || value !== shortUrl) return;

        try {
            let copiedToClipboard = false;
            if (navigator.clipboard?.writeText) {
                try {
                    await navigator.clipboard.writeText(shortUrl);
                    copiedToClipboard = true;
                } catch {
                    // A denied Clipboard API may still allow copying from a selected field.
                }
            }
            if (!copiedToClipboard) {
                // shortcut: legacy copy supports HTTP demos; prefer Clipboard API once HTTPS is available.
                const previousFocus = document.activeElement;
                const field = document.createElement('textarea');
                field.value = shortUrl;
                field.readOnly = true;
                field.style.cssText = 'position:fixed;top:0;left:0;opacity:0;font-size:16px';
                document.body.appendChild(field);
                try {
                    field.focus({ preventScroll: true });
                    field.select();
                    if (!document.execCommand('copy')) throw new Error('Copy was blocked');
                } finally {
                    field.remove();
                    previousFocus?.focus({ preventScroll: true });
                }
            }
            setCopied(true);
            announce('Short URL copied to clipboard.');
        } catch {
            setCopied(false);
            const input = formRef.current.querySelector('#url');
            input.focus({ preventScroll: true });
            input.select();
            announce('Could not access clipboard. Select and copy the short URL from the field.', true);
        }
    }

    async function switchUrl(requested) {
        if (busy) return;
        const target = requested ?? (mode === 'short' ? 'long' : 'short');
        if (pair.current) {
            setValue(target === 'short' ? pair.current.short : pair.current.original);
            setMode(target);
            setCopied(false);
            announce(target === 'short' ? 'Short URL restored. Reset to create another URL.' : 'Original URL restored.');
            return;
        }
        if (target === 'long' || mode === 'short') return;
        let original = value.trim();
        const hostWithPort = /^(?:localhost|[^/?#:\s]+\.[^/?#:\s]+):\d+(?=[/?#]|$)/i.test(original);
        if (original && (!/^[a-z][a-z\d+.-]*:/i.test(original) || hostWithPort)) {
            original = original.startsWith('//') ? `https:${original}` : `https://${original}`;
        }
        // Validate the normalized DOM value before React applies the state update.
        const input = formRef.current.querySelector('#url');
        input.value = original;
        input.setCustomValidity('');
        let destination;
        try {
            destination = new URL(original);
            if (/[\s%]/.test(destination.hostname)) throw new TypeError('Invalid hostname');
        } catch {
            if (original) input.setCustomValidity('Enter a valid URL.');
        }
        setValue(original);
        if (!formRef.current.reportValidity()) return;
        if (!['http:', 'https:'].includes(destination.protocol)) {
            announce('Enter a URL starting with https:// or http://.', true);
            return;
        }
        const expirationDate = new Date(expiredAt);
        if (!expiredAt || Number.isNaN(expirationDate.getTime()) || expirationDate.getTime() <= Date.now()) {
            announce('Choose an expiration time in the future.', true);
            return;
        }
        const expirationUtc = expirationDate.toISOString();
        setBusy(true);
        setMode('short');
        announce('Shortening your URL…');
        try {
            const short = await shortenUrl(original, expiredAt, shortCode);
            pair.current = { original, short, expiredAt: expirationUtc };
            setValue(short);
            setCopied(false);
            onCreated?.();
            announce(`Short URL ready. Expires ${formatExpiration(expirationDate)}. Click or stretch the button right to restore the original.`);
        } catch (error) {
            setMode('long');
            announce(error instanceof Error
                ? error.message
                : 'Could not shorten this URL. Check that the shortening service is running and try again.', true);
        } finally {
            setBusy(false);
        }
    }

    function handleSubmit(event) {
        event.preventDefault();
        switchUrl();
    }

    function handleInput(event) {
        event.target.setCustomValidity('');
        const next = event.target.value;
        setValue(next);
        setMode(pair.current && next === pair.current.short ? 'short' : 'long');
        setCopied(false);
        announce('');
    }

    function handleKeyDown(event) {
        if (!['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
        event.preventDefault();
        switchUrl(event.key === 'ArrowLeft' ? 'short' : 'long');
    }

    function handlePointerDown(event) {
        if (busy || !event.isPrimary || event.button !== 0) return;
        suppressClick.current = false;
        const fieldSpace = fieldSpaceRef.current;
        const control = controlRef.current;
        const compactStyle = getComputedStyle(control).getPropertyValue('--compact-width');
        // Read the responsive compact target from CSS without changing the visible field.
        const compactProbe = document.createElement('div');
        compactProbe.style.cssText = `position:absolute;visibility:hidden;width:${compactStyle};height:0;pointer-events:none`;
        fieldSpace.append(compactProbe);
        const minWidth = compactProbe.getBoundingClientRect().width;
        compactProbe.remove();
        drag.current = {
            id: event.pointerId,
            start: event.clientX,
            origin: control.getBoundingClientRect().width,
            minWidth,
            maxWidth: fieldSpace.clientWidth,
            delta: 0,
            moved: false,
        };
        event.currentTarget.setPointerCapture(event.pointerId);
    }

    useLayoutEffect(() => {
        // Prevent typing into the static export before React can retain input.
        setReady(true);
        const space = fieldSpaceRef.current;
        const control = controlRef.current;
        const input = control?.querySelector('#url');
        const button = control?.querySelector('.url-toggle');
        const measure = measureRef.current;
        if (!space || !control || !input || !button || !measure) return undefined;

        const px = (style, property) => Number.parseFloat(style[property]) || 0;

        function updateWidth() {
            const inputStyle = getComputedStyle(input);
            const controlStyle = getComputedStyle(control);
            measure.style.font = inputStyle.font;
            measure.style.letterSpacing = inputStyle.letterSpacing;

            const inputExtra = px(inputStyle, 'paddingLeft') + px(inputStyle, 'paddingRight')
                + px(inputStyle, 'borderLeftWidth') + px(inputStyle, 'borderRightWidth');
            const controlExtra = px(controlStyle, 'paddingLeft') + px(controlStyle, 'paddingRight')
                + px(controlStyle, 'borderLeftWidth') + px(controlStyle, 'borderRightWidth')
                + px(controlStyle, 'columnGap');
            const wanted = measure.getBoundingClientRect().width + inputExtra
                + button.getBoundingClientRect().width + controlExtra + 2;

            setCompactWidth(Math.min(space.clientWidth, Math.ceil(wanted)));
        }

        updateWidth();
        const observer = new ResizeObserver(updateWidth);
        observer.observe(space);
        return () => observer.disconnect();
    }, [value, busy]);

    function handlePointerMove(event) {
        const current = drag.current;
        if (!current || event.pointerId !== current.id) return;
        current.delta = event.clientX - current.start;
        if (Math.abs(current.delta) > 6) current.moved = true;
        if (!current.moved) return;
        setDragWidth(Math.max(current.minWidth, Math.min(current.maxWidth, current.origin + current.delta)));
    }

    function endDrag(event) {
        const finished = drag.current;
        if (!finished || event.pointerId !== finished.id) return;
        drag.current = null;
        setDragWidth(null);
        const button = event.currentTarget;
        if (button.hasPointerCapture(event.pointerId)) button.releasePointerCapture(event.pointerId);
        if (!finished.moved) return;
        suppressClick.current = true;
        if (event.type === 'pointerup' && Math.abs(finished.delta) >= 16) {
            switchUrl(finished.delta < 0 ? 'short' : 'long');
        }
    }

    function handleClick(event) {
        if (suppressClick.current && event.detail !== 0) {
            event.preventDefault();
            suppressClick.current = false;
        }
    }

    function selectExpiration(days) {
        const expiration = new Date();
        expiration.setDate(expiration.getDate() + days);
        setExpiredAt(toLocalDateTimeInputValue(expiration));
        announce('');
    }

    const dragging = dragWidth !== null;
    const label = busy ? 'Shortening…' : mode === 'short' ? 'Expand it!' : 'Shorten it!';
    const minimumExpiration = new Date();
    minimumExpiration.setSeconds(0, 0);
    minimumExpiration.setMinutes(minimumExpiration.getMinutes() + 1);

    return (
        <form ref={formRef} className="url-form" noValidate onSubmit={handleSubmit} onReset={resetForm} aria-busy={busy || undefined}>
            <label htmlFor="url">Paste your URL</label>
            <div ref={fieldSpaceRef} className="url-field-space">
                <div
                    ref={controlRef}
                    className={dragging ? 'url-control is-dragging' : 'url-control'}
                    data-mode={mode}
                    style={{
                        '--compact-width': compactWidth == null ? undefined : `${compactWidth}px`,
                        '--drag-width': dragging ? `${dragWidth}px` : undefined,
                    }}
                >
                    <input
                        type="url"
                        name="url"
                        id="url"
                        required
                        placeholder="https://example.com/your-long-link"
                        aria-describedby="url-hint url-status"
                        value={value}
                        onChange={handleInput}
                        readOnly={!ready || busy || Boolean(pair.current)}
                    />
                    <button
                        className="url-toggle"
                        type="submit"
                        aria-describedby="url-hint"
                        disabled={!ready || busy}
                        onKeyDown={handleKeyDown}
                        onPointerDown={handlePointerDown}
                        onPointerMove={handlePointerMove}
                        onPointerUp={endDrag}
                        onPointerCancel={endDrag}
                        onLostPointerCapture={endDrag}
                        onClick={handleClick}
                    >
                        <span className="toggle-label">{label}</span>
                    </button>
                </div>
                <span ref={measureRef} className="url-measure" aria-hidden="true">
                    {value || 'https://example.com/your-long-link'}
                </span>
            </div>

            <label htmlFor="short-code">Custom public short code (optional)</label>
            <input
                type="text"
                name='short_code'
                id='short-code'
                className='short-code-input'
                value={shortCode}
                onChange={(event) => {
                    setShortCode(event.target.value);
                    announce('');
                }}
                pattern="[A-Za-z0-9]{1,32}"
                maxLength={32}
                title="Use 1-32 letters or digits"
                placeholder="e.g. mylink"
                autoCapitalize="none"
                spellCheck={false}
                aria-describedby="short-code-hint url-status"
                disabled={!ready || busy || Boolean(pair.current)}
            />
            <p id="short-code-hint" className="url-hint">
                Choose the code in your shared link. It must be unique across all users. Leave blank to generate one.
            </p>
            <label htmlFor="expired-at">Expiration date and time</label>
            <input
                className="expiration-input"
                type="datetime-local"
                name="expired_at"
                id="expired-at"
                lang="en"
                required
                min={toLocalDateTimeInputValue(minimumExpiration)}
                aria-describedby="url-status"
                value={expiredAt}
                onChange={(event) => {
                    setExpiredAt(event.target.value);
                    announce('');
                }}
                disabled={!ready || busy || Boolean(pair.current)}
            />

            <fieldset className="expiration-presets" role='group' aria-label='Quick expiration'>
                {[
                    { label: '1 day', days: 1 },
                    { label: '1 week', days: 7 },
                    { label: '1 month', days: 30}
                ].map(({label, days}) => (
                    <button
                        key={days}
                        type='button'
                        className='expiration-chip'
                        disabled={!ready || busy || Boolean(pair.current)}
                        onClick={() => selectExpiration(days)}
                    >{label}</button>
                ))}
            </fieldset>

            <p id="url-hint" className="url-hint">Links without a protocol use https://. Pull the button left to shorten. Stretch it right to expand. Or click to switch.</p>
            {mode === 'short' && pair.current?.short === value && (
                <button
                    className={copied ? 'copy-button is-copied' : 'copy-button'}
                    type="button"
                    onClick={copyShortUrl}
                >
                    {copied ? '✓ Copied!' : 'Copy short URL'}
                </button>
            )}
            <button className="reset-button" type="reset" disabled={busy}>
                Reset
            </button>
            <p id="url-status" className="url-status" role="status" aria-live="polite" data-error={String(status.error)}>{status.message}</p>
        </form>
    );
}
