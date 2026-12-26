package client_test

import (
	"context"
	"sort"
	"sync"
	"testing"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/client"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

// Bots think at half the real delay so 100 full matches fit in about a minute.
// Match balance and real durations are covered by duel.TestDuelBalanceSimulation.
const botTestTimeScale = 0.5

func runBotPair(ctx context.Context, wsURL string, mode duel.Mode, skillA, skillB int, seed int64, lessonsA, lessonsB []string) (client.BotResult, client.BotResult, error) {
	codeCh := make(chan string, 1)
	var wg sync.WaitGroup
	var resA, resB client.BotResult
	var errA, errB error

	wg.Add(1)
	go func() {
		defer wg.Done()
		resA, errA = client.RunBot(ctx, client.BotConfig{
			URL:       wsURL,
			Host:      true,
			Mode:      mode,
			Name:      "BotA",
			Cleared:   lessonsA,
			Skill:     skillA,
			TimeScale: botTestTimeScale,
			Seed:      seed,
			OnRoom: func(code string) {
				select {
				case codeCh <- code:
				default:
				}
			},
		})
	}()

	var code string
	select {
	case code = <-codeCh:
	case <-ctx.Done():
		wg.Wait()
		return resA, resB, ctx.Err()
	}

	wg.Add(1)
	go func() {
		defer wg.Done()
		resB, errB = client.RunBot(ctx, client.BotConfig{
			URL:       wsURL,
			Host:      false,
			Code:      code,
			Mode:      mode,
			Name:      "BotB",
			Cleared:   lessonsB,
			Skill:     skillB,
			TimeScale: botTestTimeScale,
			Seed:      seed + 10000,
		})
	}()

	wg.Wait()
	if errA != nil {
		return resA, resB, errA
	}
	if errB != nil {
		return resA, resB, errB
	}
	return resA, resB, nil
}

func TestBotMatches50EachMode(t *testing.T) {
	srv, err := server.Start(server.Config{
		Addr:          "127.0.0.1:0",
		MaxConnsPerIP: 500,
		MaxJoinPerMin: 500,
		MaxRooms:      200,
		Countdown:     20 * time.Millisecond,
		TickInterval:  100 * time.Millisecond,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Shutdown(context.Background())

	wsURL := "ws://" + srv.Addr() + "/v1/duel"
	lessons := []string{"1.1", "1.2", "1.3", "1.4", "1.5"}

	const matchesPerMode = 50
	modes := []duel.Mode{duel.ModeNormal, duel.ModeHardcore}
	results := map[duel.Mode][]time.Duration{
		duel.ModeNormal:   make([]time.Duration, matchesPerMode),
		duel.ModeHardcore: make([]time.Duration, matchesPerMode),
	}

	var mu sync.Mutex
	var firstErr error
	var wg sync.WaitGroup

	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Minute)
	defer cancel()

	for mIdx, mode := range modes {
		for i := 0; i < matchesPerMode; i++ {
			wg.Add(1)
			go func(mode duel.Mode, idx int, seed int64) {
				defer wg.Done()
				resA, resB, err := runBotPair(ctx, wsURL, mode, 3, 3, seed, lessons, lessons)
				if err != nil {
					mu.Lock()
					if firstErr == nil {
						firstErr = err
					}
					mu.Unlock()
					return
				}
				if resA.MatchID == "" || resA.MatchID != resB.MatchID {
					mu.Lock()
					if firstErr == nil {
						firstErr = context.Canceled
					}
					mu.Unlock()
					return
				}
				mu.Lock()
				results[mode][idx] = resA.Duration
				mu.Unlock()
			}(mode, i, int64(mIdx*1000+i+1))
		}
	}

	wg.Wait()
	if firstErr != nil {
		t.Fatalf("bot match failed: %v", firstErr)
	}

	for _, mode := range modes {
		durs := results[mode]
		sort.Slice(durs, func(i, j int) bool { return durs[i] < durs[j] })
		median := (durs[matchesPerMode/2-1] + durs[matchesPerMode/2]) / 2
		minD := durs[0]
		maxD := durs[matchesPerMode-1]
		t.Logf("BOT_STATS mode=%s count=%d median=%s min=%s max=%s",
			mode, matchesPerMode, median.Round(100*time.Millisecond), minD.Round(100*time.Millisecond), maxD.Round(100*time.Millisecond))
	}
}
