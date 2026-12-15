# Deploying LendShelf

Status at writing (15 Dec 2026): code + tests done locally
(Gno v1.8.1, `gno test` 4/4, `gno lint` clean). **Not yet deployed.**
Deployment needs the project owner's own key — nobody else should
create or hold that mnemonic.

Hackathon timing that matters (from the official DoraHacks page):
since 11 Dec 2026 every build must be live on **mainnet** to be
judged. The organizers send mainnet GNOT to the testnet deployer
address of builds that pass initial screening; the second and final
batch goes out 16 Dec 2026 13:00 UTC to builds passing screening by
**16 Dec 2026 01:00 UTC**. After that, mainnet deployment gas +
storage deposit must be self-funded. Submission deadline is
18 Dec 2026 01:00 UTC.

## 1. Create the deploy key (owner, in a browser/terminal you control)

```sh
gnokey add lendshelf
```

Back up the mnemonic offline. Never share it with anyone, including
agents. The same key deploys to testnet and mainnet (the organizers
send mainnet GNOT to the testnet deployer address).

## 2. Point the module at your address

Edit `gnomod.toml`:

```toml
module = "gno.land/r/<your-g1-address>/lendshelf"
gno = "0.9"
```

Also update the realm address in `lendshelf_test.gno`
(`chain.PackageAddress(...)`) and re-run `gno test -v .` — a public
realm path is permanent, deploy only on green tests.

## 3. Testnet (Onyx, chain `onyx-1`)

1. Claim testnet GNOT at https://faucet.gno.land (hCaptcha step).
2. Simulate, then deploy:

```sh
gnokey maketx addpkg \
  -pkgpath gno.land/r/<your-g1-address>/lendshelf \
  -pkgdir . \
  -gas-wanted <from -simulate only> -gas-fee <N>ugnot \
  -max-deposit <cap>ugnot \
  -chainid onyx-1 -remote https://rpc.onyx.testnets.gno.land:443 \
  -simulate only lendshelf
# repeat without -simulate only once the numbers look right
```

Fee must be denominated in `ugnot`; storage deposit is charged per
byte on top of gas.

3. Verify on gnoweb: `https://onyx.testnets.gno.land/r/<your-g1-address>/lendshelf`
4. Seed the shelf (list 2–3 tools, run one borrow/return) so judges
   and the demo video show a living shelf — commands in README.md.

## 4. Submit on DoraHacks

Submit the BUIDL with the public repo link, the testnet deployment
link and the demo video **before 16 Dec 2026 01:00 UTC** to be in
the final mainnet-GNOT screening batch.

## 5. Mainnet (chain `gnoland-1`)

Once the organizer GNOT arrives at the deployer address, repeat the
addpkg against mainnet with the same key:

```sh
gnokey maketx addpkg \
  -pkgpath gno.land/r/<your-g1-address>/lendshelf \
  -pkgdir . \
  -gas-wanted <from -simulate only> -gas-fee <N>ugnot \
  -max-deposit <cap>ugnot \
  -chainid gnoland-1 -remote https://rpc.gno.land:443 \
  -simulate only lendshelf
```

Then edit the DoraHacks BUIDL details and add at the top:

```
Mainnet deployment link: https://gno.land/r/<your-g1-address>/lendshelf
Mainnet realm or package path: gno.land/r/<your-g1-address>/lendshelf
```

Save before 18 Dec 2026 01:00 UTC. Winners complete KYC before
payout (organizer deadline 22 Dec 2026).
