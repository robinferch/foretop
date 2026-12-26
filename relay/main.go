// Foretop relay: passes Frigate's Web Push messages on to Apple's push service.
//
// Frigate encrypts every message for one device (RFC 8291). The relay has no key to
// read them. It keeps no list of devices either: the address it hands out carries the
// device token, signed with the relay's own secret.
package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	maxBody    = 2900 // base64 of this plus the alert still fits Apple's 4096 bytes
	perMinute  = 120
	minimumTTL = time.Hour // Frigate sends TTL 0; a phone that is briefly offline should still get it
)

var (
	tokenPattern  = regexp.MustCompile(`^[0-9a-f]{64,200}$`)
	serverPattern = regexp.MustCompile(`^[0-9A-Fa-f-]{36}$`)
	b64           = base64.RawURLEncoding
)

type target struct {
	Token   string `json:"t"`
	Sandbox bool   `json:"s,omitempty"`
	Server  string `json:"i"`
	Nonce   string `json:"n"` // makes every address unique, so revoking one never affects the next
}

type relay struct {
	publicURL, accessKey, topic string
	secret                      []byte
	apns                        *apns
	revoked                     *revocations
	limits                      *limiter
	trustProxy                  bool
}

// --- Apple -----------------------------------------------------------------

type apns struct {
	keyID, teamID       string
	key                 *ecdsa.PrivateKey
	client              *http.Client
	production, sandbox string
	mu                  sync.Mutex
	token               string
	issued              time.Time
}

func loadKey(data []byte) (*ecdsa.PrivateKey, error) {
	block, _ := pem.Decode(data)
	if block == nil {
		return nil, errors.New("the APNs key is not a .p8 file")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("the APNs key is not an EC key")
	}
	return key, nil
}

// bearer returns the provider token. Apple wants it renewed between 20 and 60 minutes.
func (a *apns) bearer() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.token != "" && time.Since(a.issued) < 40*time.Minute {
		return a.token, nil
	}
	now := time.Now()
	head := b64.EncodeToString([]byte(fmt.Sprintf(`{"alg":"ES256","kid":%q}`, a.keyID)))
	claims := b64.EncodeToString([]byte(fmt.Sprintf(`{"iss":%q,"iat":%d}`, a.teamID, now.Unix())))
	digest := sha256.Sum256([]byte(head + "." + claims))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, digest[:])
	if err != nil {
		return "", err
	}
	signature := make([]byte, 64)
	r.FillBytes(signature[:32])
	s.FillBytes(signature[32:])
	a.token, a.issued = head+"."+claims+"."+b64.EncodeToString(signature), now
	return a.token, nil
}

func (a *apns) send(to target, topic string, payload []byte, ttl time.Duration) (int, string, error) {
	bearer, err := a.bearer()
	if err != nil {
		return 0, "", err
	}
	host := a.production
	if to.Sandbox {
		host = a.sandbox
	}
	request, err := http.NewRequest(http.MethodPost, host+"/3/device/"+to.Token, bytes.NewReader(payload))
	if err != nil {
		return 0, "", err
	}
	request.Header.Set("authorization", "bearer "+bearer)
	request.Header.Set("apns-topic", topic)
	request.Header.Set("apns-push-type", "alert")
	request.Header.Set("apns-priority", "10")
	request.Header.Set("apns-expiration", strconv.FormatInt(time.Now().Add(ttl).Unix(), 10))
	response, err := a.client.Do(request)
	if err != nil {
		return 0, "", err
	}
	defer response.Body.Close()
	var answer struct {
		Reason string `json:"reason"`
	}
	_ = json.NewDecoder(io.LimitReader(response.Body, 4096)).Decode(&answer)
	return response.StatusCode, answer.Reason, nil
}

// --- Addresses ---------------------------------------------------------------

func (s *relay) sign(payload string) string {
	mac := hmac.New(sha256.New, s.secret)
	mac.Write([]byte(payload))
	return b64.EncodeToString(mac.Sum(nil))
}

func (s *relay) seal(to target) string {
	data, _ := json.Marshal(to)
	payload := b64.EncodeToString(data)
	return payload + "." + s.sign(payload)
}

func (s *relay) open(id string) (target, bool) {
	var to target
	payload, signature, found := strings.Cut(id, ".")
	if !found || !hmac.Equal([]byte(signature), []byte(s.sign(payload))) {
		return to, false
	}
	data, err := b64.DecodeString(payload)
	return to, err == nil && json.Unmarshal(data, &to) == nil
}

// revocations remembers addresses that were turned off, as hashes, one per line.
type revocations struct {
	mu   sync.RWMutex
	path string
	set  map[string]bool
}

func loadRevocations(path string) (*revocations, error) {
	r := &revocations{path: path, set: map[string]bool{}}
	data, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	for _, line := range strings.Fields(string(data)) {
		r.set[line] = true
	}
	return r, nil
}

func fingerprint(id string) string {
	sum := sha256.Sum256([]byte(id))
	return hex.EncodeToString(sum[:])
}

func (r *revocations) has(id string) bool {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.set[fingerprint(id)]
}

func (r *revocations) add(id string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	key := fingerprint(id)
	if r.set[key] {
		return nil
	}
	file, err := os.OpenFile(r.path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	defer file.Close()
	if _, err := fmt.Fprintln(file, key); err != nil {
		return err
	}
	r.set[key] = true
	return nil
}

// limiter allows a fixed number of calls a minute for each key.
type limiter struct {
	mu     sync.Mutex
	window int64
	counts map[string]int
}

func (l *limiter) allow(key string, limit int) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if now := time.Now().Unix() / 60; now != l.window || l.counts == nil {
		l.window, l.counts = now, map[string]int{}
	}
	l.counts[key]++
	return l.counts[key] <= limit
}

// --- HTTP ----------------------------------------------------------------------

func reply(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func fail(w http.ResponseWriter, status int, message string) {
	reply(w, status, map[string]string{"error": message})
}

func (s *relay) address(r *http.Request) string {
	if s.trustProxy {
		// The last entry is the one our own proxy added; earlier ones can be made up.
		parts := strings.Split(r.Header.Get("X-Forwarded-For"), ",")
		if last := strings.TrimSpace(parts[len(parts)-1]); last != "" {
			return last
		}
	}
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	return host
}

// guard limits the app-facing calls and checks the optional access key.
func (s *relay) guard(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.limits.allow("app "+s.address(r), 20) {
			fail(w, http.StatusTooManyRequests, "Too many tries. Wait a minute.")
			return
		}
		if s.accessKey != "" && subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+s.accessKey)) != 1 {
			fail(w, http.StatusUnauthorized, "Wrong access key.")
			return
		}
		r.Body = http.MaxBytesReader(w, r.Body, 4096)
		next(w, r)
	}
}

func (s *relay) register(w http.ResponseWriter, r *http.Request) {
	var body struct{ Token, Environment, Server string }
	if json.NewDecoder(r.Body).Decode(&body) != nil || !tokenPattern.MatchString(body.Token) || !serverPattern.MatchString(body.Server) {
		fail(w, http.StatusBadRequest, "The device address is not valid.")
		return
	}
	nonce := make([]byte, 9)
	_, _ = rand.Read(nonce)
	id := s.seal(target{Token: body.Token, Sandbox: body.Environment == "sandbox", Server: body.Server, Nonce: b64.EncodeToString(nonce)})
	reply(w, http.StatusOK, map[string]string{"endpoint": s.publicURL + "/push/" + id})
}

func (s *relay) unregister(w http.ResponseWriter, r *http.Request) {
	var body struct{ Endpoint string }
	if json.NewDecoder(r.Body).Decode(&body) != nil {
		fail(w, http.StatusBadRequest, "The request is not valid.")
		return
	}
	id := body.Endpoint[strings.LastIndex(body.Endpoint, "/")+1:]
	if _, ok := s.open(id); !ok {
		fail(w, http.StatusNotFound, "This address is not from this relay.")
		return
	}
	if err := s.revoked.add(id); err != nil {
		log.Printf("could not save a revocation: %v", err)
		fail(w, http.StatusInternalServerError, "The relay could not save this.")
		return
	}
	reply(w, http.StatusOK, map[string]bool{"success": true})
}

func (s *relay) push(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	to, ok := s.open(id)
	if !ok {
		fail(w, http.StatusNotFound, "Unknown address.")
		return
	}
	if s.revoked.has(id) {
		fail(w, http.StatusGone, "This device turned alerts off.")
		return
	}
	if !s.limits.allow("push "+to.Token, perMinute) {
		w.Header().Set("Retry-After", "60")
		fail(w, http.StatusTooManyRequests, "Too many messages for this device.")
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		fail(w, http.StatusRequestEntityTooLarge, "The message is too large.")
		return
	}
	if r.Header.Get("Content-Encoding") != "aes128gcm" || len(body) < 86 {
		fail(w, http.StatusBadRequest, "The message is not encrypted Web Push.")
		return
	}
	payload, _ := json.Marshal(map[string]any{
		// Shown only if the device can't decrypt the message.
		"aps":    map[string]any{"alert": map[string]string{"title": "Frigate", "loc-key": "New activity"}, "sound": "default", "mutable-content": 1},
		"body":   base64.StdEncoding.EncodeToString(body),
		"server": to.Server,
	})
	ttl := minimumTTL
	if seconds, err := strconv.Atoi(r.Header.Get("TTL")); err == nil {
		ttl = min(max(ttl, time.Duration(min(seconds, 28*86400))*time.Second), 28*24*time.Hour)
	}
	status, reason, err := s.apns.send(to, s.topic, payload, ttl)
	switch {
	case err != nil:
		log.Printf("Apple could not be reached: %v", err)
		fail(w, http.StatusBadGateway, "Apple could not be reached.")
	case status == http.StatusOK:
		w.WriteHeader(http.StatusCreated)
	case status == http.StatusGone || reason == "BadDeviceToken" || reason == "DeviceTokenNotForTopic":
		log.Printf("Apple no longer knows this device (%s)", reason)
		fail(w, http.StatusGone, "This device is gone.")
	default:
		log.Printf("Apple refused a message: %d %s", status, reason)
		fail(w, http.StatusBadGateway, "Apple refused the message: "+reason)
	}
}

func (s *relay) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { reply(w, http.StatusOK, map[string]bool{"ok": true}) })
	mux.HandleFunc("POST /v1/register", s.guard(s.register))
	mux.HandleFunc("POST /v1/unregister", s.guard(s.unregister))
	mux.HandleFunc("POST /push/{id}", s.push)
	return mux
}

// --- Start ---------------------------------------------------------------------

func env(name, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(name)); value != "" {
		return value
	}
	return fallback
}

// loadSecret creates the signing secret on first start and keeps it next to the revocations.
func loadSecret(path string) ([]byte, error) {
	data, err := os.ReadFile(path)
	if err == nil && len(data) >= 32 {
		return data, nil
	}
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	secret := make([]byte, 32)
	if _, err := rand.Read(secret); err != nil {
		return nil, err
	}
	return secret, os.WriteFile(path, secret, 0o600)
}

func setup() (*relay, error) {
	public, err := url.Parse(strings.TrimRight(env("PUBLIC_URL", ""), "/"))
	if err != nil || public.Scheme != "https" || public.Host == "" || public.Port() != "" && public.Port() != "443" {
		return nil, errors.New("set PUBLIC_URL to this relay's public https address on port 443, such as https://push.example.com")
	}
	keyID, teamID := env("APNS_KEY_ID", ""), env("APNS_TEAM_ID", "")
	if keyID == "" || teamID == "" {
		return nil, errors.New("set APNS_KEY_ID and APNS_TEAM_ID")
	}
	data, err := os.ReadFile(env("APNS_KEY_FILE", "/run/secrets/apns.p8"))
	if err != nil {
		return nil, fmt.Errorf("could not read the APNs key: %w", err)
	}
	key, err := loadKey(data)
	if err != nil {
		return nil, err
	}
	folder := env("DATA_DIR", "/data")
	secret, err := loadSecret(filepath.Join(folder, "secret"))
	if err != nil {
		return nil, fmt.Errorf("could not use the data folder: %w", err)
	}
	revoked, err := loadRevocations(filepath.Join(folder, "revoked"))
	if err != nil {
		return nil, fmt.Errorf("could not use the data folder: %w", err)
	}
	return &relay{
		publicURL: public.String(), accessKey: env("ACCESS_KEY", ""), topic: env("APNS_TOPIC", "de.robinferch.foretop"),
		secret: secret, revoked: revoked, limits: &limiter{}, trustProxy: env("TRUST_PROXY", "") == "true",
		apns: &apns{
			keyID: keyID, teamID: teamID, key: key,
			client:     &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: true, IdleConnTimeout: 5 * time.Minute}},
			production: "https://api.push.apple.com", sandbox: "https://api.sandbox.push.apple.com",
		},
	}, nil
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "health" {
		response, err := http.Get("http://127.0.0.1:" + env("PORT", "8080") + "/healthz")
		if err != nil || response.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		return
	}
	s, err := setup()
	if err != nil {
		log.Fatal(err)
	}
	if s.accessKey == "" {
		log.Print("ACCESS_KEY is not set: anyone who knows the address can register a device")
	}
	server := &http.Server{Addr: ":" + env("PORT", "8080"), Handler: s.handler(), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 30 * time.Second, IdleTimeout: time.Minute}
	log.Printf("relay for %s is listening on %s", s.publicURL, server.Addr)
	log.Fatal(server.ListenAndServe())
}
