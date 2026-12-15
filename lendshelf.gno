// Package lendshelf is a neighborhood tool-lending shelf that lives
// entirely in one Gno realm.
//
// Owners list tools with a per-day fee and a refundable deposit (both
// in ugnot). A borrower escrows deposit + fee into the realm, takes
// the tool, and gets the deposit back on return — minus a late fee of
// one day's fee per late day, capped at the deposit. The owner is
// paid the rental fee (plus any late fee) when the tool comes back.
// No admin key, no off-chain database: listings, loans, escrow and
// ratings are realm state, and Render is the public shelf page.
package lendshelf

import (
	"chain"
	"chain/banker"
	"chain/runtime"
	"chain/runtime/unsafe"
	"strconv"
	"strings"
)

const (
	denom = "ugnot"

	// BlocksPerDay is the realm's rental clock. Gno.land targets
	// roughly one block every few seconds; the shelf deliberately
	// counts rental days in block height so due dates are exact,
	// auditable on-chain values instead of wall-clock guesses.
	BlocksPerDay = 14400

	maxNameRunes = 60
	maxDescRunes = 240
	maxDays      = 30
)

type Tool struct {
	ID          int
	Owner       address
	Name        string
	Description string
	DailyFee    int64 // ugnot per rental day
	Deposit     int64 // ugnot, refundable
	Listed      bool  // owner has it on the shelf
	Borrower    address
	DueHeight   int64
	EscrowFee   int64 // fee held for the current loan
	Borrows     int
	Returns     int
	LateReturns int
	RatingSum   int
	RatingCount int
	// LastBorrower may rate the tool once after returning it.
	LastBorrower address
	Rated        bool
}

var (
	tools       []*Tool
	nextID      = 1
	totalLoans  int
	totalReturn int
	totalLate   int
)

// ListTool puts a tool on the shelf and returns its id.
func ListTool(cur realm, name, description string, dailyFeeUgnot, depositUgnot int64) int {
	owner := caller(cur)
	name = clean(name, maxNameRunes)
	description = clean(description, maxDescRunes)
	if name == "" {
		panic("tool name is required")
	}
	if dailyFeeUgnot < 0 {
		panic("daily fee cannot be negative")
	}
	if depositUgnot <= 0 {
		panic("deposit must be positive so borrowers have skin in the game")
	}
	t := &Tool{
		ID:          nextID,
		Owner:       owner,
		Name:        name,
		Description: description,
		DailyFee:    dailyFeeUgnot,
		Deposit:     depositUgnot,
		Listed:      true,
	}
	nextID++
	tools = append(tools, t)
	return t.ID
}

// Borrow escrows deposit + fee for `days` rental days. Attach at
// least that many ugnot to the call; any excess is refunded at once.
func Borrow(cur realm, toolID int, days int) {
	borrower := caller(cur)
	runtime.AssertOriginCall()
	t := mustTool(toolID)
	if !t.Listed {
		panic("tool is not on the shelf")
	}
	if t.Borrower != "" {
		panic("tool is already borrowed")
	}
	if borrower == t.Owner {
		panic("owners cannot borrow their own tool")
	}
	if days < 1 || days > maxDays {
		panic("rental length must be 1-30 days")
	}
	fee := t.DailyFee * int64(days)
	want := t.Deposit + fee
	sent := unsafe.OriginSend().AmountOf(denom)
	if sent < want {
		panic("attach deposit + fee: need " + strconv.FormatInt(want, 10) + " ugnot, got " + strconv.FormatInt(sent, 10))
	}
	if sent > want {
		send(cur, borrower, sent-want)
	}
	t.Borrower = borrower
	t.EscrowFee = fee
	t.DueHeight = runtime.ChainHeight() + int64(days)*BlocksPerDay
	t.Borrows++
	totalLoans++
}

// ReturnTool closes the current loan. The borrower gets the deposit
// back minus any late fee; the owner receives fee + late fee. Only
// the borrower can return, so nobody can force-close a loan early
// and pocket the deposit.
func ReturnTool(cur realm, toolID int) {
	who := caller(cur)
	t := mustTool(toolID)
	if t.Borrower == "" {
		panic("tool is not borrowed")
	}
	if who != t.Borrower {
		panic("only the borrower can return this tool")
	}
	lateFee := int64(0)
	if now := runtime.ChainHeight(); now > t.DueHeight {
		lateDays := (now - t.DueHeight + BlocksPerDay - 1) / BlocksPerDay
		lateFee = lateDays * t.DailyFee
		if lateFee > t.Deposit {
			lateFee = t.Deposit
		}
		t.LateReturns++
		totalLate++
	}
	refund := t.Deposit - lateFee
	ownerPay := t.EscrowFee + lateFee
	borrower := t.Borrower
	owner := t.Owner
	// Clear loan state before paying out.
	t.Borrower = ""
	t.EscrowFee = 0
	t.DueHeight = 0
	t.Returns++
	t.LastBorrower = borrower
	t.Rated = false
	totalReturn++
	if refund > 0 {
		send(cur, borrower, refund)
	}
	if ownerPay > 0 {
		send(cur, owner, ownerPay)
	}
}

// UnlistTool takes a tool off the shelf. Blocked mid-loan so an owner
// cannot strand a borrower's escrow.
func UnlistTool(cur realm, toolID int) {
	who := caller(cur)
	t := mustTool(toolID)
	if who != t.Owner {
		panic("only the owner can unlist this tool")
	}
	if t.Borrower != "" {
		panic("tool is borrowed; wait for its return")
	}
	t.Listed = false
}

// RelistTool puts an unlisted tool back on the shelf.
func RelistTool(cur realm, toolID int) {
	who := caller(cur)
	t := mustTool(toolID)
	if who != t.Owner {
		panic("only the owner can relist this tool")
	}
	t.Listed = true
}

// RateTool lets the most recent borrower leave one 1-5 star rating
// after returning the tool.
func RateTool(cur realm, toolID int, stars int) {
	who := caller(cur)
	t := mustTool(toolID)
	if stars < 1 || stars > 5 {
		panic("stars must be 1-5")
	}
	if who != t.LastBorrower || t.Rated {
		panic("only the last borrower can rate, once, after returning")
	}
	t.RatingSum += stars
	t.RatingCount++
	t.Rated = true
}

// Quote returns the exact ugnot a borrower must attach for a loan:
// deposit + dailyFee*days.
func Quote(toolID int, days int) int64 {
	t := mustTool(toolID)
	if days < 1 || days > maxDays {
		panic("rental length must be 1-30 days")
	}
	return t.Deposit + t.DailyFee*int64(days)
}

// Stats returns shelf-wide counters for dashboards and judges.
func Stats() (listed int, onLoan int, loans int, returns int, late int) {
	for _, t := range tools {
		if t.Listed {
			listed++
		}
		if t.Borrower != "" {
			onLoan++
		}
	}
	return listed, onLoan, totalLoans, totalReturn, totalLate
}

// caller is whoever crossed into this realm. Using cur.Previous()
// (never an address parameter, never tx-origin) means a calling
// realm can only ever act as itself, not as the wallet behind it.
func caller(cur realm) address {
	who := cur.Previous().Address()
	if who == "" {
		panic("missing caller")
	}
	return who
}

func mustTool(toolID int) *Tool {
	for _, t := range tools {
		if t.ID == toolID {
			return t
		}
	}
	panic("no tool with id " + strconv.Itoa(toolID))
}

func send(cur realm, to address, amount int64) {
	banker.NewBanker(banker.BankerTypeRealmSend, cur).
		SendCoins(cur.Address(), to, chain.NewCoins(chain.NewCoin(denom, amount)))
}

// clean trims, bounds and strips markdown-breaking characters so
// Render stays safe for arbitrary user text.
func clean(s string, maxRunes int) string {
	s = strings.TrimSpace(s)
	replacer := strings.NewReplacer("\n", " ", "\r", " ", "|", "/", "#", "", "<", "", ">", "", "`", "'")
	s = replacer.Replace(s)
	r := []rune(s)
	if len(r) > maxRunes {
		s = string(r[:maxRunes])
	}
	return s
}

func status(t *Tool) string {
	switch {
	case !t.Listed:
		return "unlisted"
	case t.Borrower != "":
		return "on loan until height " + strconv.FormatInt(t.DueHeight, 10)
	default:
		return "available"
	}
}

func rating(t *Tool) string {
	if t.RatingCount == 0 {
		return "unrated"
	}
	// One decimal place without floats.
	tenths := t.RatingSum * 10 / t.RatingCount
	return strconv.Itoa(tenths/10) + "." + strconv.Itoa(tenths%10) +
		" (" + strconv.Itoa(t.RatingCount) + " ratings)"
}

// Render is the public shelf page served by gnoweb.
func Render(path string) string {
	if strings.HasPrefix(path, "tool/") {
		id, err := strconv.Atoi(strings.TrimPrefix(path, "tool/"))
		if err != nil {
			return "# LendShelf\n\nUnknown tool path.\n"
		}
		for _, t := range tools {
			if t.ID == id {
				return renderTool(t)
			}
		}
		return "# LendShelf\n\nNo tool with that id yet.\n"
	}
	var b strings.Builder
	b.WriteString("# LendShelf\n\n")
	b.WriteString("A neighborhood tool library in one Gno realm. Owners list tools, ")
	b.WriteString("borrowers escrow a refundable deposit plus the rental fee in ugnot, ")
	b.WriteString("and returning late costs one day's fee per late day, capped at the deposit. ")
	b.WriteString("Listings, loans, escrow and ratings all live on-chain; there is no admin key.\n\n")
	listed, onLoan, loans, returns, late := Stats()
	b.WriteString("**Shelf:** " + strconv.Itoa(listed) + " listed · " +
		strconv.Itoa(onLoan) + " on loan · " + strconv.Itoa(loans) + " loans · " +
		strconv.Itoa(returns) + " returns · " + strconv.Itoa(late) + " late\n\n")
	if len(tools) == 0 {
		b.WriteString("The shelf is empty. Be the first to list a tool with `ListTool`.\n")
	}
	for _, t := range tools {
		b.WriteString("## #" + strconv.Itoa(t.ID) + " " + t.Name + " — " + status(t) + "\n\n")
		if t.Description != "" {
			b.WriteString(t.Description + "\n\n")
		}
		b.WriteString("- Owner: `" + string(t.Owner) + "`\n")
		b.WriteString("- Fee: " + strconv.FormatInt(t.DailyFee, 10) + " ugnot/day · Deposit: " +
			strconv.FormatInt(t.Deposit, 10) + " ugnot (refundable)\n")
		b.WriteString("- Borrowed " + strconv.Itoa(t.Borrows) + " times · " + rating(t) + "\n\n")
	}
	b.WriteString("## How to use\n\n")
	b.WriteString("1. `ListTool(name, description, dailyFeeUgnot, depositUgnot)` — list a tool.\n")
	b.WriteString("2. `Quote(toolID, days)` — exact ugnot to attach.\n")
	b.WriteString("3. `Borrow(toolID, days)` with deposit + fee attached — excess is refunded.\n")
	b.WriteString("4. `ReturnTool(toolID)` — deposit back minus any late fee; owner gets fee + late fee.\n")
	b.WriteString("5. `RateTool(toolID, stars)` — last borrower rates 1-5 once.\n")
	return b.String()
}

func renderTool(t *Tool) string {
	var b strings.Builder
	b.WriteString("# #" + strconv.Itoa(t.ID) + " " + t.Name + "\n\n")
	if t.Description != "" {
		b.WriteString(t.Description + "\n\n")
	}
	b.WriteString("- Status: " + status(t) + "\n")
	b.WriteString("- Owner: `" + string(t.Owner) + "`\n")
	if t.Borrower != "" {
		b.WriteString("- Borrower: `" + string(t.Borrower) + "`\n")
	}
	b.WriteString("- Fee: " + strconv.FormatInt(t.DailyFee, 10) + " ugnot/day\n")
	b.WriteString("- Deposit: " + strconv.FormatInt(t.Deposit, 10) + " ugnot (refundable)\n")
	b.WriteString("- Loans: " + strconv.Itoa(t.Borrows) + " · Returns: " + strconv.Itoa(t.Returns) +
		" · Late: " + strconv.Itoa(t.LateReturns) + "\n")
	b.WriteString("- Rating: " + rating(t) + "\n")
	return b.String()
}
