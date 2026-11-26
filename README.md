# TradeChat

Enhanced fork of **Giselbaer's** `TradeChat` for Vanilla WoW 1.12.1 / Turtle WoW.

Logs completed trades (gold, stacked items, and slot-7 enchants) to chat with persistent searchable history, automatic recent-trade reminders, anti-scam change alerts, session gold stats, and an optional history browser UI. Written in strict Lua 5.0 with zero external library dependencies.

---

## Optional Client DLL Mods

`TradeChat` runs standalone on stock WoW 1.12.1 with **no required DLL mods**. When installed, the following client mods are detected automatically at `PLAYER_LOGIN`:

| Mod | Role |
|---|---|
| **ClassicAPI** | Cross-faction class coloring via `C_PlayerCache.GetPlayerInfoByName` when the partner is not currently targeted/moused over. |
| **UnitXP SP3** | Flashes the Windows taskbar icon (`UnitXP("notify", "taskbarIcon")`) on incoming `TRADE_REQUEST` while alt-tabbed (with cooldown). |
| **Nampower** | Exports saved trade history to `CustomData/TradeChat_Export.txt` or `.csv` via `WriteCustomFile`. |
| **SuperWoW** | Fallback file export to `imports/TradeChat_Export*.txt` via `ExportFile` when Nampower is absent. |

Optional addon integration:
- **pfUI:** Automatically skins the `/tc ui` history browser window when `pfUI` is loaded.

---

## Features

- **Server-Confirmed Trade Logging:** Snapshots gold, items (slots 1–6, automatically merging duplicate stacks), and slot-7 enchants ("Will not be traded"), and only logs when the server confirms `ERR_TRADE_COMPLETE`.
- **Recent-Trade Reminder:** When opening a trade window (`TRADE_SHOW`), automatically reminds you of your most recent completed trade with that player within the configured time window (default: 30 minutes) — ideal for enchanters, jewelcrafters, and crafters handling materials and tips across multiple trades.
- **Anti-Scam Alerts:** Prints a red warning and plays a warning sound if the trade partner lowers their gold or removes/swaps/reduces an item in the trade window.
- **Persistent History & Searchable UI (`/tc` / `/tc ui`):** Saves up to 100 completed trades in `TradeChatDB` across sessions/reloads. Includes a movable, Escape-closable history browser with live filtering, full item/enchant tooltips, Shift-Click chat linking, and Right-Click manual whisper receipts.
- **Session & Saved Gold Statistics (`/tc stats`):** Tracks trade count, gold received, gold given, and net gold.
- **Manual Whisper Receipts (`/tc whisper [index]`):** Opt-in only (never auto-whispers). Sends a clean summary receipt to the trade partner on demand.
- **Custom Chat Frame Routing (`/tc frame <1..7>`):** Route trade logs to a dedicated chat tab.
- **Cross-Faction Safe:** Resolves partner class via `UnitClass("NPC")`, target/mouseover, and optional ClassicAPI `C_PlayerCache` without faction assumptions.

---

## Slash Commands

`/tc` or `/tradechat`:

- `/tc` or `/tc ui` — Toggle the Trade History window
- `/tc last [N]` — Print the last `N` trades (default `5`)
- `/tc find <text>` — Search saved trades by player, item, enchant, or zone
- `/tc stats` — Show session and all-time gold summary
- `/tc whisper [index]` — Manually whisper a receipt for the latest (or `#index`) trade
- `/tc export [txt|csv]` — Export saved trade history via Nampower or SuperWoW
- `/tc frame <1..7>` — Route trade logs to `ChatFrame1..7`
- `/tc items` — Toggle logging traded items & enchants in chat
- `/tc zero` — Toggle logging 0g/empty trades
- `/tc remind [min|on|off]` — Toggle or set the recent-trade reminder window (minutes)
- `/tc scam` — Toggle anti-scam trade-change warnings
- `/tc cancel` — Toggle logging cancelled/failed trades
- `/tc notify` — Toggle UnitXP SP3 taskbar notification on incoming trade requests
- `/tc clear confirm` — Erase saved trade history
- `/tc mods` — Show detected client DLL mods
- `/tc trace` — Toggle debug tracing

---

## What Was Fixed & Improved vs Original (`v0.0.1`)

- **Fixed missing Ace2 library crash:** Original `TradeChat.lua` called `AceLibrary("AceAddon-2.0"):new("AceConsole-2.0", "AceEvent-2.0")` even though `AceAddon-2.0` and `AceConsole-2.0` were missing from `Libs/` and `TradeChat.toc`. Rewrote the addon in pure Lua 5.0 with zero library dependencies.
- **Fixed stale gold carry-over bug:** Original addon never reset `TradeChat.otherMoney` between trades, causing subsequent 0g trades to falsely report gold from a previous (or cancelled) trade.
- **Fixed premature logging on `TRADE_ACCEPT_UPDATE(1, 1)`:** Now waits for server confirmation (`UI_INFO_MESSAGE` == `ERR_TRADE_COMPLETE`) while safely handling `TRADE_CLOSED` ordering and trade failure errors (`ERR_TRADE_BAG_FULL`, etc.).
- **Added full trade details:** Displays class-colored partner name, both received and given gold, merged item links with quantities, and slot-7 enchants.
- **Added QoL & safety features:** Recent-trade reminders, anti-scam warnings, persistent `TradeChatDB` history, searchable UI with `pfUI` auto-skinning, session stats, manual whisper receipts, file export (Nampower/SuperWoW), and UnitXP SP3 taskbar alerts.
