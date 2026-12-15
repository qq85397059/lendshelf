package lendshelf

import (
	"chain"
	"chain/banker"
	"strings"
	"testing"
)

var (
	alice = address("g1dmt3sa5ucvecxuhf3j6ne5r0e3z4x7h6c03xc0")
	bob   = address("g1akeqsvhucjt8gf5yupyzjxsjd29wv8fayng37c")
	carol = address("g1skl80cuz8zq3lul9pgz5pc35l2pfzgxgfpsqkx")
)

// NOTE: testing.SetRealm must be called inline in each test (it
// mutates the first non-testing frame), so tests spell it out.

func balance(who address) int64 {
	return banker.NewReadonlyBanker().GetCoin(who, denom)
}

func reset() {
	tools = nil
	nextID = 1
	totalLoans = 0
	totalReturn = 0
	totalLate = 0
	testing.SetHeight(1000)
}

func TestListBorrowReturnOnTime(cur realm, t *testing.T) {
	reset()
	realmAddr := chain.PackageAddress("gno.land/r/dev/lendshelf")

	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(nil)
	id := ListTool(cross(cur), "Cordless drill", "18V, two batteries", 1000, 50000)
	if id != 1 {
		t.Fatalf("first tool id = %d, want 1", id)
	}
	if got := Quote(id, 3); got != 53000 {
		t.Fatalf("Quote(1,3) = %d, want 53000", got)
	}

	// Bob borrows for 3 days, overpaying by 7000 to check the refund.
	testing.IssueCoins(realmAddr, chain.NewCoins(chain.NewCoin(denom, 60000)))
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(nil)
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin(denom, 60000)))
	Borrow(cross(cur), id, 3)
	if got := balance(bob); got != 7000 {
		t.Fatalf("bob excess refund = %d, want 7000", got)
	}
	listed, onLoan, loans, _, _ := Stats()
	if listed != 1 || onLoan != 1 || loans != 1 {
		t.Fatalf("stats listed=%d onLoan=%d loans=%d", listed, onLoan, loans)
	}
	if !strings.Contains(Render(""), "on loan") {
		t.Fatalf("render should show the drill on loan:\n%s", Render(""))
	}

	// Return one day later: full deposit back, owner gets the 3000 fee.
	testing.SetHeight(1000 + BlocksPerDay)
	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(nil)
	ReturnTool(cross(cur), id)
	if got := balance(bob); got != 57000 {
		t.Fatalf("bob after return = %d, want 57000 (7000 refund + 50000 deposit)", got)
	}
	if got := balance(alice); got != 3000 {
		t.Fatalf("alice fee = %d, want 3000", got)
	}

	testing.SetRealm(testing.NewUserRealm(bob))
	testing.SetOriginSend(nil)
	RateTool(cross(cur), id, 5)
	if !strings.Contains(Render("tool/1"), "5.0 (1 ratings)") {
		t.Fatalf("tool page should show rating:\n%s", Render("tool/1"))
	}
}

func TestLateReturnFeeCappedAtDeposit(cur realm, t *testing.T) {
	reset()
	realmAddr := chain.PackageAddress("gno.land/r/dev/lendshelf")

	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(nil)
	id := ListTool(cross(cur), "Pressure washer", "140 bar", 2000, 5000)

	testing.IssueCoins(realmAddr, chain.NewCoins(chain.NewCoin(denom, 7000)))
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(nil)
	testing.SetOriginSend(chain.NewCoins(chain.NewCoin(denom, 7000)))
	Borrow(cross(cur), id, 1)

	// 10 days late: late fee would be 20000, capped at the 5000 deposit.
	testing.SetHeight(1000 + 11*BlocksPerDay)
	testing.SetRealm(testing.NewUserRealm(carol))
	testing.SetOriginSend(nil)
	ReturnTool(cross(cur), id)
	if got := balance(carol); got != 0 {
		t.Fatalf("carol refund = %d, want 0 (deposit fully covers late fee)", got)
	}
	if got := balance(alice); got != 7000 {
		t.Fatalf("alice payout = %d, want 7000 (2000 fee + 5000 late)", got)
	}
	_, _, _, returns, late := Stats()
	if returns != 1 || late != 1 {
		t.Fatalf("returns=%d late=%d, want 1/1", returns, late)
	}
}

func TestUnlistAndRelist(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	testing.SetOriginSend(nil)
	id := ListTool(cross(cur), "Ladder", "3m step ladder", 500, 10000)
	UnlistTool(cross(cur), id)
	if !strings.Contains(Render(""), "unlisted") {
		t.Fatalf("render should show ladder unlisted")
	}
	RelistTool(cross(cur), id)
	if !strings.Contains(Render(""), "available") {
		t.Fatalf("render should show ladder available")
	}
}

func TestRenderEmptyShelf(t *testing.T) {
	reset()
	if !strings.Contains(Render(""), "shelf is empty") {
		t.Fatalf("empty render missing guidance:\n%s", Render(""))
	}
}
