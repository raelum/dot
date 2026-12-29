---
name: hush
description: Securely log into websites, fill credit cards, and hand off live Chromium tabs in Termux:X11 using hush without seeing real secrets. Use for logins, payment forms, or manual X11 interaction.
---

# Hush Browser & Surrogate Swap

Never ask for real passwords or card numbers in chat. All `hush` commands output JSON. Drive Termux:X11 Chromium with `hush web` (direct/no-proxy by default; cookies persist in `~/.config/hush/chrome-profile`, `hush web reset` wipes it, idle sessions auto-close after 10m).

## 1. Saved Logins & Cards (`--proxy`)

1. **Discover (no biometric prompt):**
   ```bash
   hush logins "<url>"   # check saved logins for a site (omit <url> to list all)
   hush cards            # list saved card IDs, brands, and last4
   ```
   - If no saved login matches `<url>`, hand off via `hush web takeover "<url>"` immediately.
2. **Unlock** (triggers biometric/PIN on phone; pass `--ttl <sec>` up to 600 if handing off via `takeover`, default 120s):
   ```bash
   hush login "<url>" [--user <username>]   # login lease for <url>
   hush card <id> "<url>"                   # card lease scoped strictly to <url>
   ```
   - Tell the user to approve the biometric/PIN prompt on their phone. If it fails/denies/times out, stop and ask — never retry in a loop.
3. **Open, fill & submit** (`web fill` clears existing text and pierces open shadow DOM):
   ```bash
   hush web open "<url>" --proxy && hush web snap
   hush web fill '<selector>' '<surrogate>'
   hush web click '<submit-selector>' && hush web snap
   ```
   - On anti-bot interstitials ("Verifying browser..."), wait ~2s and re-run `hush web snap`.
   - **Always single-quote surrogates** (escape `'` as `'\''`) so bash never expands `$`/`&`/backticks.
   - Use `hush web shot` to inspect visually, or `hush web takeover` if the user wants to review/submit manually.
4. **Verify & clean up:**
   ```bash
   hush status   # confirm "swap" in audit; on "cse-detected" (client-side encryption), run: hush web close && hush web takeover "<url>"
   hush revoke && hush web close
   ```

## 2. Manual X11 Handoff (`hush web takeover`)

Use for CAPTCHAs, 2FA/passkeys, SSO, unsaved logins, or manual review/submit. Always pass `--reason` explaining what to do, and repeatable `--selector` flags (primary target first) for each element the user should interact with — `hush` scrolls the first visible target into view and pipes viewport boxes + scale to `~/.config/hush/takeover-hook`.

```bash
hush web takeover [url] --reason "Solve CAPTCHA and click Submit" --selector '<captcha>' --selector '<submit>'
```

- Non-blocking: keeps any visible Termux:X11 Chromium tab untouched (form state + proxy/direct mode), brings Termux:X11 to the foreground, and exits immediately (pass `[url]` if no session is active).
- If a `--proxy` session is rejected by a CAPTCHA/SSO check, run `hush web close && hush web takeover "<url>" --reason "..."` for a clean direct session.
- End your turn and ask the user to reply when done; then continue with `hush web snap`.
