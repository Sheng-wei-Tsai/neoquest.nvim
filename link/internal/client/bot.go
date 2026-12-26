package client

import (
	"bufio"
	"context"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"sync"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
)

type BotConfig struct {
	URL       string
	Pin       string
	RootCAs   *x509.CertPool
	Code      string // if empty and Host==true, creates room; else joins Code
	Host      bool
	Mode      duel.Mode
	Name      string
	Cleared   []string
	Skill     int     // 1..5
	Seed      int64   // RNG seed for deterministic behavior
	TimeScale float64 // 1.0 = real time; optional for unit tests
	OnRoom    func(code string)
}

type BotResult struct {
	Result   string
	Reason   string
	MatchID  string
	Duration time.Duration
	Stats    *proto.StatsPayload
}

type botProfile struct {
	thinkBase  time.Duration
	perKey     time.Duration
	jitter     time.Duration
	critProb   float64
	missProb   float64
	castProb   float64
}

// Skill profiles calibrated so:
// - Skill 1 is slow & beatable by someone who just finished lesson 1.2 (~7-9s/rep, frequent mistakes).
// - Skill 3 produces normal matches comfortably within 45-150s (~4.5-6.5s/rep).
// - Skill 5 is fast & accurate (~1.8-2.8s/rep).
func profileForSkill(skill int) botProfile {
	switch skill {
	case 1:
		return botProfile{
			thinkBase: 3200 * time.Millisecond,
			perKey:    1100 * time.Millisecond,
			jitter:    1500 * time.Millisecond,
			critProb:  0.40,
			missProb:  0.22,
			castProb:  0.30,
		}
	case 2:
		return botProfile{
			thinkBase: 2400 * time.Millisecond,
			perKey:    850 * time.Millisecond,
			jitter:    1200 * time.Millisecond,
			critProb:  0.58,
			missProb:  0.14,
			castProb:  0.60,
		}
	case 3:
		return botProfile{
			thinkBase: 1900 * time.Millisecond,
			perKey:    700 * time.Millisecond,
			jitter:    1000 * time.Millisecond,
			critProb:  0.72,
			missProb:  0.09,
			castProb:  0.85,
		}
	case 4:
		return botProfile{
			thinkBase: 1300 * time.Millisecond,
			perKey:    500 * time.Millisecond,
			jitter:    700 * time.Millisecond,
			critProb:  0.84,
			missProb:  0.05,
			castProb:  0.95,
		}
	default:
		return botProfile{
			thinkBase: 850 * time.Millisecond,
			perKey:    350 * time.Millisecond,
			jitter:    450 * time.Millisecond,
			critProb:  0.93,
			missProb:  0.02,
			castProb:  1.00,
		}
	}
}

// RunBotFromStdin reads the target from the first stdin line ({"url":...} or {"invite":...})
// and runs the bot.
func RunBotFromStdin(ctx context.Context, stdin io.Reader, cfg BotConfig) (BotResult, error) {
	sc := bufio.NewScanner(stdin)
	sc.Buffer(make([]byte, 0, proto.MaxMessageBytes), proto.MaxMessageBytes*2)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return BotResult{}, err
		}
		return BotResult{}, errors.New("missing target line on stdin")
	}
	dialCfg, invCode, err := parseTargetLine(sc.Bytes())
	if err != nil {
		return BotResult{}, err
	}
	cfg.URL = dialCfg.URL
	cfg.Pin = dialCfg.Pin
	if cfg.Code == "" && invCode != "" {
		cfg.Code = invCode
	}
	return RunBot(ctx, cfg)
}

// RunBot connects to the server and plays one complete match.
func RunBot(ctx context.Context, cfg BotConfig) (BotResult, error) {
	if cfg.Skill < 1 {
		cfg.Skill = 1
	}
	if cfg.Skill > 5 {
		cfg.Skill = 5
	}
	if cfg.Name == "" {
		cfg.Name = fmt.Sprintf("Bot_%d", cfg.Skill)
	}
	if len(cfg.Cleared) == 0 {
		cfg.Cleared = []string{"1.1", "1.2", "1.3", "1.4", "1.5"}
	}
	if cfg.Mode == "" {
		cfg.Mode = duel.ModeNormal
	}
	if cfg.TimeScale <= 0 {
		cfg.TimeScale = 1.0
	}
	seed := cfg.Seed
	if seed == 0 {
		seed = time.Now().UnixNano()
	}
	rng := rand.New(rand.NewSource(seed))
	prof := profileForSkill(cfg.Skill)

	conn, err := Dial(ctx, DialConfig{
		URL:     cfg.URL,
		Pin:     cfg.Pin,
		RootCAs: cfg.RootCAs,
	})
	if err != nil {
		return BotResult{}, err
	}
	defer conn.CloseNow()

	var writeMu sync.Mutex
	send := func(v any) error {
		b, err := json.Marshal(v)
		if err != nil {
			return err
		}
		writeMu.Lock()
		defer writeMu.Unlock()
		wCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
		defer cancel()
		return conn.Write(wCtx, websocket.MessageText, b)
	}

	if err := send(map[string]any{
		"t":       "hello",
		"v":       proto.Version,
		"name":    cfg.Name,
		"cleared": cfg.Cleared,
	}); err != nil {
		return BotResult{}, err
	}

	type dealItem struct {
		round int
		idx   int
		repID string
		par   int
		curse string
	}

	var (
		mu        sync.Mutex
		queue     []dealItem
		energy    int
		hasLock   bool
		started   bool
		startTime time.Time
		sentReady bool
		castSeq   int
		lastRound int
	)
	dealWake := make(chan struct{}, 16)
	doneCh := make(chan BotResult, 1)
	errCh := make(chan error, 1)

	const maxBotQueue = 8

	// Reader loop
	go func() {
		for {
			_, rawData, err := conn.Read(ctx)
			if err != nil {
				select {
				case errCh <- err:
				default:
				}
				return
			}
			data, _, serr := proto.SanitizeServerMessage(rawData)
			if serr != nil {
				select {
				case errCh <- errors.New("invalid server message"):
				default:
				}
				return
			}
			var peek struct {
				Type string `json:"t"`
			}
			if err := json.Unmarshal(data, &peek); err != nil {
				continue
			}

			switch peek.Type {
			case "welcome":
				if cfg.Host {
					_ = send(map[string]any{"t": "create", "mode": string(cfg.Mode)})
				} else if cfg.Code != "" {
					_ = send(map[string]any{"t": "join", "code": cfg.Code})
				}
			case "peer":
				var m proto.ServerMessage
				if json.Unmarshal(data, &m) == nil && m.Status == "join_request" && cfg.Host {
					_ = send(map[string]any{"t": "accept", "yes": true})
				}
			case "room":
				var m proto.ServerMessage
				if json.Unmarshal(data, &m) == nil {
					if cfg.Host && cfg.OnRoom != nil && len(m.Players) >= 2 && m.Players[1] == "" {
						cfg.OnRoom(m.Code)
					}
					// Check if lockable lessons are in room
					d := deck.NewDealer(1, m.Lessons)
					mu.Lock()
					hasLock = d.HasLockable()
					needReady := len(m.Players) >= 2 && m.Players[0] != "" && m.Players[1] != "" && !sentReady
					if needReady {
						sentReady = true
					}
					mu.Unlock()
					if needReady {
						_ = send(map[string]any{"t": "ready"})
					}
				}
			case "deal":
				var m proto.ServerMessage
				if json.Unmarshal(data, &m) == nil {
					r, ok := deck.ByID(m.Rep)
					if !ok {
						select {
						case errCh <- errors.New("unknown rep id from server"):
						default:
						}
						return
					}
					par := m.Par
					if par <= 0 {
						par = r.Par
					}
					mu.Lock()
					if !started {
						started = true
						startTime = time.Now()
					}
					// If a new round started, flush stale reps from previous rounds.
					if len(queue) > 0 && queue[0].round != m.Round {
						queue = nil
					}
					if len(queue) >= maxBotQueue {
						mu.Unlock()
						select {
						case errCh <- errors.New("server exceeded rep queue bound"):
						default:
						}
						return
					}
					queue = append(queue, dealItem{
						round: m.Round,
						idx:   m.Idx,
						repID: m.Rep,
						par:   par,
						curse: m.Curse,
					})
					mu.Unlock()
					select {
					case dealWake <- struct{}{}:
					default:
					}
				}
			case "state":
				var st proto.StateMessage
				if json.Unmarshal(data, &st) == nil {
					mu.Lock()
					energy = st.You.Energy
					mu.Unlock()
				}
			case "match_end":
				var m proto.ServerMessage
				if json.Unmarshal(data, &m) == nil {
					mu.Lock()
					dur := time.Since(startTime)
					if !started {
						dur = 0
					}
					mu.Unlock()
					doneCh <- BotResult{
						Result:   m.Result,
						Reason:   m.Reason,
						MatchID:  m.MatchID,
						Duration: dur,
						Stats:    m.Stats,
					}
					return
				}
			case "error":
				var m proto.ServerMessage
				if json.Unmarshal(data, &m) == nil {
					if m.Code == "not_found" || m.Code == "rejected" || m.Code == "version" || m.Code == "room_full" {
						// Never echo remote message text.
						errCh <- fmt.Errorf("server error: %s", m.Code)
						return
					}
				}
			}
		}
	}()

	// Player loop
	for {
		select {
		case res := <-doneCh:
			return res, nil
		case err := <-errCh:
			return BotResult{}, err
		case <-ctx.Done():
			return BotResult{}, ctx.Err()
		case <-dealWake:
		}

		for {
			mu.Lock()
			if len(queue) == 0 {
				mu.Unlock()
				break
			}
			cur := queue[0]
			nrg := energy
			canLock := hasLock
			mu.Unlock()

			// Cast spell if energy is full
			if nrg >= duel.CastCost && rng.Float64() < prof.castProb {
				choices := []string{"FOG", "SURGE"}
				if canLock {
					choices = append(choices, "LOCK")
				}
				spell := choices[rng.Intn(len(choices))]
				mu.Lock()
				if cur.round != lastRound {
					lastRound = cur.round
					castSeq = 0
				}
				castSeq++
				seq := castSeq
				energy = 0
				mu.Unlock()
				_ = send(map[string]any{"t": "cast", "kind": spell, "seq": seq})
			}

			// Compute human-like delay for this rep
			delay := prof.thinkBase + time.Duration(cur.par)*prof.perKey + time.Duration(rng.Int63n(int64(prof.jitter)+1))
			if cur.curse != "" {
				delay += 500 * time.Millisecond
			}
			delay = time.Duration(float64(delay) * cfg.TimeScale)
			// Respect server's 10ms/key minimum
			minDelay := time.Duration(cur.par+4) * 15 * time.Millisecond
			if delay < minDelay {
				delay = minDelay
			}

			timer := time.NewTimer(delay)
			select {
			case res := <-doneCh:
				timer.Stop()
				return res, nil
			case err := <-errCh:
				timer.Stop()
				return BotResult{}, err
			case <-ctx.Done():
				timer.Stop()
				return BotResult{}, ctx.Err()
			case <-timer.C:
			}

			// Re-check if round changed while sleeping
			mu.Lock()
			if len(queue) == 0 || queue[0].round != cur.round || queue[0].idx != cur.idx {
				mu.Unlock()
				continue
			}
			mu.Unlock()

			if rng.Float64() < prof.missProb {
				_ = send(map[string]any{
					"t":     "miss",
					"round": cur.round,
					"idx":   cur.idx,
					"rep":   cur.repID,
					"keys":  duel.OverrunLimit(cur.par) + 1,
				})
				// Retry same rep on next iteration
				continue
			}

			keys := cur.par
			if rng.Float64() >= prof.critProb {
				keys = cur.par + 1 + rng.Intn(2)
			}
			_ = send(map[string]any{
				"t":     "solve",
				"round": cur.round,
				"idx":   cur.idx,
				"rep":   cur.repID,
				"keys":  keys,
			})

			mu.Lock()
			if len(queue) > 0 && queue[0].round == cur.round && queue[0].idx == cur.idx {
				queue = queue[1:]
			}
			mu.Unlock()
		}
	}
}
