---
name: hush
description: Securely log into websites and fill credit cards in Chrome using hush without ever seeing real passwords or card numbers. Use whenever a browser task requires authentication or payment details.
---

# Hush Browser, Manual Login & Surrogate Checkout Workflow

Never ask the user to paste real passwords or credit card numbers into chat. Use `hush web` (Chromium on Termux:X11 with Playwright and a persistent profile at `~/.config/hush/chrome-profile`). `hush web open` runs **direct (no proxy) by default**; pass `--proxy` only when submitting surrogates through the `hush` Android app (`com.hush.vault`).

## Manual Login & CAPTCHA/2FA Handoff (Zero-CDP, Zero-Proxy)

Whenever a site requires a login, CAPTCHA, or 2FA check — never try to solve or bypass it. Hand off directly to the user in **Termux:X11**:

```bash
hush web takeover [url]
```

- Closes any CDP browser, launches plain Chromium (no `--remote-debugging-port`, no proxy) on Termux:X11 with the shared `~/.config/hush/chrome-profile`, opens the Termux:X11 app, and posts an ongoing notification with a **Done** button.
- The user logs in directly with native touch/scroll and either closes Chromium (`×`) or taps **Done**; `hush web` automatically reopens with the saved cookies/session persisted.
- If the user is already logged in from a previous session, `hush web open "<url>"` reuses `~/.config/hush/chrome-profile` directly.

## Surrogate Checkout Workflow (Credit Cards)

1. **Unlock the card entry first** (keeps `GET` and `POST` on one proxied connection):
   ```bash
   hush unlock <id> --host "<url-or-host>" --json
   ```
   - Prompts the user in the `hush` Android app via fingerprint or device PIN and, on first use for a new host, asks them to approve (`Allow once` / `Trust always` / `Deny`).
   - Returns surrogates (`surrogates`) — never real card numbers or CVVs.
   - If `hush unlock` fails (not paired, app service stopped, cancelled/denied, or timed out), stop immediately and ask the user — never retry in a loop.
2. **Open the checkout page with `--proxy` and inspect forms:**
   ```bash
   hush web open "<url>" --proxy
   hush web snap
   ```
3. **Fill and submit** the returned surrogates:
   ```bash
   hush web fill "<selector>" "<value>"
   hush web click "<submit-selector>"
   hush web snap
   ```
   - Use `hush web eval "<js>"` to extract structured data or `hush web shot` if visual inspection is needed.
   - The `hush` Android app's TLS proxy swaps surrogates → real secrets on outbound HTTPS POST/PUT/PATCH to approved hosts and scrubs any echoed secrets from responses.
4. **Verify via audit log:**
   ```bash
   hush status
   ```
   - Confirm `[swap]` occurred on the target host.
   - If `[cse-detected]` appears (client-side JS encryption), hand off the checkout URL to the user's Android browser via `termux-open-url "<checkout-url>"`.
5. **Clean up when done:**
   ```bash
   hush revoke <id>
   hush web close
   ```
   - Chromium + Termux:X11 also auto-close after 10 minutes of inactivity. Use `hush web reset` to wipe saved browser cookies/profile.
