# Mac App Store screenshots plan

Plan only: capture these once the UI is settled.

## Format

- The slot is `APP_DESKTOP`. Accepted sizes: 1280×800, 1440×900, 2560×1600 or 2880×1800.
- Make every image 2880×1800 (16:10), PNG or JPEG, with no alpha channel. Apple allows 1 to 10.
- Check with `sips -g hasAlpha FILE`, then `asc screenshots validate --path DIR --device-type DESKTOP`.

## Shots, in order

| # | Screen | Caption | Setup |
|---|---|---|---|
| 1 | The overlay, mid-focus, over a full-screen writing app | **Your task and time, on top of every app** | Task "Write the launch post", about 17 minutes left. Enlarge the overlay in an inset, since it's only 300×84 pt. |
| 2 | The "Why are you stopping early?" prompt | **Quit on a focus? Write down why.** | Leave the reason half typed, so the "more characters" count shows and "Stop & Log" is disabled. |
| 3 | The Journal window | **Every finished focus, every reason** | Two days with finished focuses, an early stop and a declined reminder. The 7-day totals must match the entries. |
| 4 | Calendar's day view with 🍅 events, and the app's calendar setting | **Add finished focuses to your calendar** | Use a calendar made for this, with no real events or account names. |
| 5 | A stream preview with the live timer, and the "Show in OBS" setting | **Your live timer in OBS, no plugin** | Use a real OBS text source reading status.txt. Leave out the OBS logo. |

If only three are made, use 1, 2 and 3.

## Rules

- Use the real app UI, from the build being submitted. Enlarging is fine; don't draw features the app doesn't have.
- Use made-up tasks and reasons. Show no real names, email addresses, notifications or other people's content.
- Keep prices and "free" out of the captions.
