---
name: hush
description: Securely log into websites and fill credit cards in Chrome using hush surrogates without ever seeing real passwords or card numbers. Use whenever a browser task requires authentication or payment details.
---

# Hush Surrogate Login & Checkout Workflow

Never ask the user to paste real passwords or credit card numbers into chat. Always use `hush` (`hush web` + `hush unlock`) so headed Chromium (running under `Xvfb`) routes through the `hush` Android app (`com.hush.vault`), whose isolated TLS proxy swaps short-lived surrogates on the wire for approved hosts only.

## Workflow

1. **Open the page and inspect forms** via `hush web`:
   ```bash
   hush web open "<url>"
   hush web snap
   ```
   - Confirm the exact login/checkout URL (and any third-party payment API host such as `api.stripe.com`).
2. **Unlock surrogates:**
   ```bash
   hush unlock <id> --host "<url-or-host>" --json
   ```
   - Prompts the user in the `hush` Android app via fingerprint or device PIN and, on first use for a new host, asks them to approve (`Allow once` / `Trust always` / `Deny`).
   - Returns surrogates for secret fields (`surrogates`) — never real passwords, card numbers, or CVVs.
   - If `hush unlock` fails (not paired, app service stopped, cancelled/denied, or timed out because the phone is locked/user is away), stop immediately and ask the user — never retry in a loop.
   - If you don't know the entry `<id>`, ask the user which `hush` entry name to unlock.
3. **Fill and submit** the returned surrogates using `hush web`:
   ```bash
   hush web fill "<selector>" "<value>"
   hush web click "<submit-selector>"
   hush web snap
   ```
   - Use `hush web eval "<js>"` to extract structured data (e.g. billing tables) or `hush web shot` if visual inspection is needed.
   - The `hush` Android app's TLS proxy transparently swaps surrogates -> real secrets on outbound HTTPS POST/PUT/PATCH to approved hosts and scrubs any echoed secrets from responses.
4. **Human-in-the-loop takeover (CAPTCHAs / 2FA / human checks):**
   - Never try to solve or bypass a CAPTCHA or anti-bot gate. Instead, hand the live browser viewport directly to the user:
     ```bash
     hush web takeover
     ```
   - Opens an interactive live stream of the active browser tab in the user's normal Android browser; once they complete the check and tap **Done**, continue with `hush web snap` using the same session cookies.
5. **Verify via audit log:**
   ```bash
   hush status
   ```
   - Confirm `[swap]` occurred on the target host.
   - If `[cse-detected]` appears (the site encrypts card fields in client-side JS so the proxy cannot swap them), hand off the checkout URL to the user's Android browser:
     ```bash
     termux-open-url "<checkout-url>"
     ```
6. **Clean up when done:**
   ```bash
   hush revoke <id>
   hush web close
   ```
   - Chromium + `Xvfb` also auto-close after 10 minutes of inactivity if not closed explicitly.
