package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

const (
	device = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
	server = "11111111-2222-3333-4444-555555555555"
)

type call struct {
	path   string
	header http.Header
	body   map[string]any
}

func start(t *testing.T, status int, reason string) (*relay, *httptest.Server, *[]call) {
	t.Helper()
	calls := &[]call{}
	apple := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		*calls = append(*calls, call{r.URL.Path, r.Header.Clone(), body})
		w.WriteHeader(status)
		_, _ = io.WriteString(w, `{"reason":"`+reason+`"}`)
	}))
	t.Cleanup(apple.Close)
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	revoked, err := loadRevocations(filepath.Join(t.TempDir(), "revoked"))
	if err != nil {
		t.Fatal(err)
	}
	s := &relay{publicURL: "https://push.example.com", accessKey: "door", topic: "app", secret: []byte("secret"), revoked: revoked, limits: &limiter{},
		apns: &apns{keyID: "KEY", teamID: "TEAM", key: key, client: apple.Client(), production: apple.URL, sandbox: apple.URL + "/sandbox"}}
	front := httptest.NewServer(s.handler())
	t.Cleanup(front.Close)
	return s, front, calls
}

func post(t *testing.T, url, key string, body []byte, encoding string) (int, map[string]any) {
	t.Helper()
	request, _ := http.NewRequest(http.MethodPost, url, bytes.NewReader(body))
	if key != "" {
		request.Header.Set("Authorization", "Bearer "+key)
	}
	if encoding != "" {
		request.Header.Set("Content-Encoding", encoding)
	}
	request.Header.Set("TTL", "0")
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	var answer map[string]any
	_ = json.NewDecoder(response.Body).Decode(&answer)
	return response.StatusCode, answer
}

func register(t *testing.T, front string) string {
	t.Helper()
	body := []byte(`{"token":"` + device + `","environment":"sandbox","server":"` + server + `"}`)
	status, answer := post(t, front+"/v1/register", "door", body, "")
	if status != 200 {
		t.Fatalf("register: %d %v", status, answer)
	}
	endpoint := answer["endpoint"].(string)
	if !strings.HasPrefix(endpoint, "https://push.example.com/push/") || len(endpoint) > 2048 {
		t.Fatalf("endpoint %q", endpoint)
	}
	return front + strings.TrimPrefix(endpoint, "https://push.example.com")
}

func TestForwardsEncryptedMessage(t *testing.T) {
	s, front, calls := start(t, 200, "")
	message := bytes.Repeat([]byte{7}, 400)
	if status, answer := post(t, register(t, front.URL), "", message, "aes128gcm"); status != 201 {
		t.Fatalf("got %d %v", status, answer)
	}
	sent := (*calls)[0]
	if sent.path != "/sandbox/3/device/"+device || sent.header.Get("apns-topic") != "app" || sent.header.Get("apns-push-type") != "alert" {
		t.Fatalf("wrong request %+v", sent)
	}
	if sent.body["server"] != server || sent.body["body"] != base64.StdEncoding.EncodeToString(message) {
		t.Fatalf("wrong payload %v", sent.body)
	}
	if sent.body["aps"].(map[string]any)["mutable-content"] != float64(1) {
		t.Fatal("the extension would not run")
	}
	parts := strings.Split(strings.TrimPrefix(sent.header.Get("authorization"), "bearer "), ".")
	signature, _ := b64.DecodeString(parts[2])
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if !ecdsa.Verify(&s.apns.key.PublicKey, digest[:], new(big.Int).SetBytes(signature[:32]), new(big.Int).SetBytes(signature[32:])) {
		t.Fatal("bad provider token")
	}
}

func TestRefusesWhatIsNotAllowed(t *testing.T) {
	_, front, calls := start(t, 200, "")
	address := register(t, front.URL)
	body := bytes.Repeat([]byte{1}, 200)
	checks := []struct {
		name, url, key, encoding string
		body                     []byte
		want                     int
	}{
		{"no access key", front.URL + "/v1/register", "", "", []byte(`{}`), 401},
		{"wrong access key", front.URL + "/v1/register", "window", "", []byte(`{}`), 401},
		{"bad token", front.URL + "/v1/register", "door", "", []byte(`{"token":"../x","server":"` + server + `"}`), 400},
		{"changed address", address[:len(address)-3] + "abc", "", "aes128gcm", body, 404},
		{"unsigned address", front.URL + "/push/abc", "", "aes128gcm", body, 404},
		{"not encrypted", address, "", "", body, 400},
		{"too large", address, "", "aes128gcm", bytes.Repeat([]byte{1}, maxBody+1), 413},
	}
	for _, check := range checks {
		if status, answer := post(t, check.url, check.key, check.body, check.encoding); status != check.want {
			t.Errorf("%s: got %d %v, want %d", check.name, status, answer, check.want)
		}
	}
	if len(*calls) != 0 {
		t.Errorf("Apple was called %d times", len(*calls))
	}
}

func TestLargestMessageFitsApple(t *testing.T) {
	_, front, calls := start(t, 200, "")
	if status, _ := post(t, register(t, front.URL), "", bytes.Repeat([]byte{255}, maxBody), "aes128gcm"); status != 201 {
		t.Fatal(status)
	}
	if data, _ := json.Marshal((*calls)[0].body); len(data) > 4096 {
		t.Fatalf("payload is %d bytes", len(data))
	}
}

func TestTurnedOffDeviceIsGone(t *testing.T) {
	s, front, calls := start(t, 200, "")
	address, other := register(t, front.URL), register(t, front.URL)
	if status, _ := post(t, front.URL+"/v1/unregister", "door", []byte(`{"endpoint":"`+address+`"}`), ""); status != 200 {
		t.Fatal(status)
	}
	body := bytes.Repeat([]byte{1}, 200)
	if status, _ := post(t, address, "", body, "aes128gcm"); status != 410 || len(*calls) != 0 {
		t.Fatalf("got %d after %d calls", status, len(*calls))
	}
	if status, _ := post(t, other, "", body, "aes128gcm"); status != 201 {
		t.Fatalf("another registration was affected: %d", status)
	}
	again, err := loadRevocations(s.revoked.path)
	if err != nil || !again.has(address[strings.LastIndex(address, "/")+1:]) {
		t.Fatal("the revocation did not survive a restart")
	}
}

func TestPassesOnThatADeviceIsGone(t *testing.T) {
	for reason, status := range map[string]int{"Unregistered": 410, "BadDeviceToken": 400} {
		_, front, _ := start(t, status, reason)
		if got, _ := post(t, register(t, front.URL), "", bytes.Repeat([]byte{1}, 200), "aes128gcm"); got != 410 {
			t.Errorf("%s: got %d", reason, got)
		}
	}
	_, front, _ := start(t, 403, "InvalidProviderToken")
	if got, _ := post(t, register(t, front.URL), "", bytes.Repeat([]byte{1}, 200), "aes128gcm"); got != 502 {
		t.Errorf("a wrong key must not remove devices: got %d", got)
	}
}
