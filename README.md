# LendShelf

A neighborhood tool library that lives entirely in one
[Gno.land](https://gno.land) realm. Owners list tools with a per-day
fee and a refundable deposit (both in ugnot). A borrower escrows
deposit + fee into the realm, takes the tool, and gets the deposit
back on return — minus a late fee of one day's fee per late day,
capped at the deposit. The owner is paid the rental fee (plus any
late fee) when the tool comes back.

No admin key, no off-chain database, no frontend to host: listings,
loans, escrow and ratings are realm state, and the realm's `Render`
is the public shelf page on gnoweb.

Built for the Gnome Tavern Hackathon on DoraHacks (submissions close
18 Dec 2026, 01:00 UTC).

## Status

- Realm code complete; `gno test` 4/4 passing, `gno lint` clean
  (Gno v1.8.1).
- Testnet (Onyx) and mainnet deployment: pending the deployer's
  key + faucet/mainnet GNOT step in [DEPLOY.md](DEPLOY.md). The
  module path in `gnomod.toml` is the local `gno.land/r/dev/lendshelf`
  and must be changed to the deployer's address path before deploy.

## How it works

| Function | Who | What |
| --- | --- | --- |
| `ListTool(name, description, dailyFeeUgnot, depositUgnot)` | owner | Put a tool on the shelf, returns its id |
| `Quote(toolID, days)` | anyone | Exact ugnot to attach: deposit + fee × days |
| `Borrow(toolID, days)` | borrower | Escrow deposit + fee (attach ugnot; excess refunded immediately) |
| `ReturnTool(toolID)` | borrower | Deposit back minus late fee; owner gets fee + late fee |
| `UnlistTool(toolID)` / `RelistTool(toolID)` | owner | Take a tool off / put it back on the shelf (blocked mid-loan) |
| `RateTool(toolID, stars)` | last borrower | One 1–5 star rating after returning |
| `Stats()` | anyone | Listed / on-loan / loans / returns / late counters |
| `Render(path)` | gnoweb | Shelf page; `Render("tool/<id>")` is the tool page |

Rules that matter:

- **Identity** is `cur.Previous()` — never an address parameter and
  never tx-origin — so a calling realm can only act as itself.
  `Borrow` additionally asserts an origin call before reading the
  attached-coins envelope, so no intermediate realm can consume the
  escrow payment first.
- **Rental clock** is block height: one rental day is
  `BlocksPerDay = 14400` blocks, so due heights are exact on-chain
  values. Late fee is one day's fee per started late day, capped at
  the deposit — a borrower can never owe more than they escrowed.
- **Only the borrower can return**, so nobody can force-close a loan
  and pocket the deposit; **owners cannot unlist mid-loan**, so
  escrow can never be stranded. Loan state is cleared before any
  payout.
- User text is length-bounded and stripped of markdown-breaking
  characters before it reaches `Render`.

## Run the tests

Requires the Gno toolchain v1.8.1 and a `gnolang/gno` checkout as
`GNOROOT` (the `gno` binary needs the stdlib sources):

```sh
git clone --depth 1 --branch v1.8.1 https://github.com/gnolang/gno.git
export GNOROOT=$PWD/gno
gno fmt -w .
gno lint .
gno test -v .
```

Expected: 4 tests pass — on-time borrow/return with excess refund
and owner payout, late return with the fee capped at the deposit,
unlist/relist, and the empty-shelf render.

## Example flow (after deployment)

```sh
# Owner lists a drill: 1000 ugnot/day, 50000 ugnot deposit
gnokey maketx call -pkgpath gno.land/r/<deployer>/lendshelf \
  -func ListTool -args "Cordless drill" -args "18V, two batteries" \
  -args 1000 -args 50000 \
  -gas-fee 1000000ugnot -gas-wanted 2000000 \
  -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443 <owner-key>

# Borrower takes it for 3 days: attach Quote = 50000 + 3*1000 ugnot
gnokey maketx call -pkgpath gno.land/r/<deployer>/lendshelf \
  -func Borrow -args 1 -args 3 -send 53000ugnot \
  -gas-fee 1000000ugnot -gas-wanted 2000000 \
  -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443 <borrower-key>

# Borrower returns it
gnokey maketx call -pkgpath gno.land/r/<deployer>/lendshelf \
  -func ReturnTool -args 1 \
  -gas-fee 1000000ugnot -gas-wanted 2000000 \
  -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443 <borrower-key>
```

Gas values above are starting points — simulate first
(`-simulate only`) and use the suggested values; see DEPLOY.md.

## License

MIT — see [LICENSE](LICENSE).
