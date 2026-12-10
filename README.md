# Trade Prince

An auction house addon for WoW Forever. It finds listings worth flipping, tells you how likely each one is to sell,
and helps you sell what's in your bags for a fair price.

It never buys, posts or cancels anything on its own. You click every one.

## What's in it

- **Deals** scans the auction house for listings you can resell, sell to a vendor, disenchant or carry to the other
  kind of house (Arbitrage, between a normal AH and a Blackwater AH). Each one gets a **Trust** score from 0 to 100,
  roughly the chance in 100 that it sells at the named price within two days, and a verdict of **Good**, **Maybe** or
  **Skip**. Skips stay hidden until you ask for them.
- **The sheet.** Pick a row on any tab and the item's sheet opens beside the list: how the profit adds up, the one
  button you need (Buy, Post, Cancel or Bid), what's for sale now, the prices at the normal AH and the Blackwater AH with
  your own last trades, a price chart and the best time of day to post. Sections fold away; a mark at its top opens it
  at full size.
- **Search** has a search language with saved and recent searches and a Filter Builder. **Find upgrades** lists gear
  on the auction house that's an upgrade for you and that you can afford (it needs Pawn or another gear scorer).
- **Sell** is the sheet at full size for your bags: whether each item is best posted, vendored, disenchanted or kept,
  and for the one you pick, a price 2% under the cheapest other listing or what buyers pay, whichever is lower
  (the same price the Deals tab counts on), with
  Post right under what you'd get after the cut and the deposit. Something you bought on the Deals tab remembers where
  it was meant to be sold, even after you mail it to an alt. **Post all** lists every post it would make at this
  auction house, so you can check them at a glance and then post them one click each.
- **Auctions** and **Bids** show what you have up and what's been undercut. Cancelling is one click per auction. Away
  from the auction house, Auctions shows what each of your characters had up at its last visit and how long each
  auction has left.
- **Results** shows what your Deals purchases actually made over 7, 30 or 90 days, and what each verdict promised
  against what really sold within two days. It counts all your characters together: bought on your main and sold by
  your bank alt is one flip.
- **Professions** works out how to level a profession to 300 at today's prices, three ways: the cheapest, the fastest
  (some crafts take a minute each) and one in between. Pick one and you get the ranks to train, the recipes to learn
  and where, what to make and what to buy. While your profession window is open, a line under it says what to do next.

Tooltips show what buyers pay for an item, how much of it sells, and your own last trades of it. A panel next to the
mailbox says what each auction mail brought, and on the Send tab it mails your Deals buys to one of your alts, 12 items
a mail, from one click (or a click a mail, if the game asks for that). When one of your auctions sells, a coin sound
and a line in chat tell you, wherever you are. In the settings, Buying can ask before any buy over an amount you set,
keep some gold back that no buy or bid will touch, and run dry: every buy, bid, post and cancel then only says in chat
what it would have done.

Professions and Find upgrades are addons of their own, listed under Trade Prince in the AddOns list. Untick one and it's
gone; Trade Prince runs the same without it.

## How it learns

There's nothing else to install. Trade Prince learns prices from any scan you run, and it learns what sells by
comparing two **Full scans** of the same auction house taken 15 minutes to 2 hours apart. It runs a Full scan when you
open the auction house (at most one every 15 minutes), so after a couple of visits it knows what sells. Until
then, Deals still finds deals but can't say Good, Maybe or Skip. Scans at different times of day teach it when each
item sells best, Full scans at Blackwater's house teach it what sells there, and a Full scan another addon runs counts
too.

If you run TradeSkillMaster with its desktop app, Trade Prince reads TSM's prices too: Deals says Good, Maybe or Skip
from your first visit, and no Full scan runs by itself.

## Install

1. Put the `TradePrince`, `TradePrince_Professions` and `TradePrince_Upgrades` folders in
   `World of Warcraft/_forever_/Interface/AddOns`.
2. If you have auxForever, turn it off. Both take over the auction house window, and every tooltip line would show
   twice. Trade Prince tells you at login if it's on.
3. Log in: a short welcome shows what each tab does. Then open the auction house. A Full scan starts by itself (or
   click **Scan** at the top right). Come back 15 minutes to 2 hours later for a second one, then press **Start** on
   the Deals tab.

## Commands

`/prince` (or `/tradeprince`) opens the window anywhere. So do the minimap button, the crowned coin (drag it around the
edge, or hide it with `/prince minimap`), and Trade Prince in the game's addon compartment. With the window open,
`/prince` lists every command.

| Command | What it does |
| --- | --- |
| `/prince settings` | The settings (also Options › AddOns › Trade Prince) |
| `/prince data [item]` | Where prices and sales come from and how old they are; with an item, what they say of it |
| `/prince price <item>` | Every price Trade Prince has for an item |
| `/prince ledger` | What the mailbox gave: sold, bought, expired, cancelled |
| `/prince bug` | What a bug report needs: the newest errors and recent auction house requests |

Keys, in Options › Keybindings › Trade Prince: Buy, Confirm purchase, Buy or confirm and Cancel / decline purchase for
Buy in the sheet; Next deal and Previous deal on Deals; Post on Sell; Cancel undercut on Auctions. Each works only on
its tab with the window open.

Found a bug? Type `/prince bug` (or use Report a bug in the settings) and paste what it shows into a comment on the
CurseForge page.

## Prices for other addons

Other addons can read Trade Prince's prices through the global `TradePrinceAPI`. Add `## OptionalDeps: TradePrince` to
your TOC, then check it is there before calling it:

```lua
local tp = TradePrinceAPI
if tp and tp.IsReady() then
    local price, age = tp.GetLatestPrice(itemLink)
end
```

| Call | Returns |
| --- | --- |
| `TradePrinceAPI.version` | `1`, raised when a function is added |
| `TradePrinceAPI.IsReady()` | `true` once the saved prices have loaded (at login); before that every price is nil |
| `TradePrinceAPI.GetLatestPrice(item)` | `price, age`: the price at the latest complete look at the item, and how many days ago that was |
| `TradePrinceAPI.GetUsualPrice(item)` | `price, age`: the usual price over up to 14 days, recent days counting more, and the days since the item was last seen |

`item` is an item link, an item string or an item ID; a link keeps its random ending ("of the Eagle"), which is priced
apart. Anything else returns nil, never an error. Prices are copper per item, for your realm and faction, from your own
searches and Full scans. These calls keep their names, arguments and meaning.

## Credits

Trade Prince started as a fork of [auxForever](https://www.curseforge.com/wow/addons/auxforever) by Tyler Hampton, the
Forever port of [aux](https://github.com/shirsig/aux-addon) by shirsig (used with permission), and still carries some
of their code: aux's search language, saved searches and auction tables, and auxForever's scanner. Trade Prince is MIT
licensed; `LICENSE.txt` has both notices.
