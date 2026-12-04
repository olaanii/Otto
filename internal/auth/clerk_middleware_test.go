package auth

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func createUnsignedJWT(claims map[string]interface{}) string {
	header := map[string]string{"alg": "none", "typ": "JWT"}
	hBytes, _ := json.Marshal(header)
	cBytes, _ := json.Marshal(claims)

	h64 := base64.RawURLEncoding.EncodeToString(hBytes)
	c64 := base64.RawURLEncoding.EncodeToString(cBytes)

	return h64 + "." + c64 + ".sig"
}

func signRS256JWT(t *testing.T, priv *rsa.PrivateKey, kid string, claims map[string]interface{}) string {
	t.Helper()
	header := map[string]string{"alg": "RS256", "typ": "JWT", "kid": kid}
	hBytes, err := json.Marshal(header)
	if err != nil {
		t.Fatalf("marshal header: %v", err)
	}
	cBytes, err := json.Marshal(claims)
	if err != nil {
		t.Fatalf("marshal claims: %v", err)
	}

	signingInput := base64.RawURLEncoding.EncodeToString(hBytes) + "." + base64.RawURLEncoding.EncodeToString(cBytes)
	digest := sha256.Sum256([]byte(signingInput))
	sig, err := rsa.SignPKCS1v15(rand.Reader, priv, crypto.SHA256, digest[:])
	if err != nil {
		t.Fatalf("sign jwt: %v", err)
	}
	return signingInput + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func startTestJWKSServer(t *testing.T, kid string, pub *rsa.PublicKey) *httptest.Server {
	t.Helper()
	eBytes := big.NewInt(int64(pub.E)).Bytes()
	payload := JWKSResponse{
		Keys: []JWK{
			{
				Kty: "RSA",
				Use: "sig",
				Kid: kid,
				Alg: "RS256",
				N:   base64.RawURLEncoding.EncodeToString(pub.N.Bytes()),
				E:   base64.RawURLEncoding.EncodeToString(eBytes),
			},
		},
	}
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(payload)
	}))
}

func TestClerkMiddleware_PublicEndpoints(t *testing.T) {
	middleware := NewClerkMiddleware(ClerkConfig{
		SecretKey: "live_secret_key_123",
		DevMode:   false,
	})

	handler := middleware.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	}))

	// 1. /api/health should bypass auth
	req := httptest.NewRequest(http.MethodGet, "/api/health", nil)
	rr := httptest.NewRecorder()
	handler.ServeHTTP(rr, req)

	if rr.Code != http.StatusOK {
		t.Fatalf("expected 200 OK for /api/health, got %d", rr.Code)
	}

	// 2. OPTIONS preflight should bypass auth
	reqOptions := httptest.NewRequest(http.MethodOptions, "/api/git/analyze", nil)
	rrOptions := httptest.NewRecorder()
	handler.ServeHTTP(rrOptions, reqOptions)

	if rrOptions.Code != http.StatusOK {
		t.Fatalf("expected 200 OK for OPTIONS preflight, got %d", rrOptions.Code)
	}
}

func TestClerkMiddleware_DevModeBypass(t *testing.T) {
	middleware := NewClerkMiddleware(ClerkConfig{
		SecretKey: "",
		DevMode:   true,
	})

	var userGot *UserClaims
	handler := middleware.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		user, ok := UserFromContext(r.Context())
		if ok {
			userGot = user
		}
		w.WriteHeader(http.StatusOK)
	}))

	req := httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil)
	rr := httptest.NewRecorder()
	handler.ServeHTTP(rr, req)

	if rr.Code != http.StatusOK {
		t.Fatalf("expected 200 in dev mode, got %d", rr.Code)
	}
	if userGot == nil || userGot.UserID != "user_dev_local" {
		t.Fatalf("expected dev user claims in context, got %+v", userGot)
	}

	// Forged JWT claims must never override local dev identity even when DevMode is true.
	forged := createUnsignedJWT(map[string]interface{}{
		"sub": "user_spoofed_admin",
		"exp": time.Now().Add(1 * time.Hour).Unix(),
	})
	userGot = nil
	reqForged := httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil)
	reqForged.Header.Set("Authorization", "Bearer "+forged)
	rrForged := httptest.NewRecorder()
	handler.ServeHTTP(rrForged, reqForged)

	if rrForged.Code != http.StatusOK {
		t.Fatalf("expected 200 in explicit DevMode with empty SecretKey, got %d", rrForged.Code)
	}
	if userGot == nil || userGot.UserID != "user_dev_local" {
		t.Fatalf("expected fixed user_dev_local (never spoofed claim), got %+v", userGot)
	}

	// When SecretKey is configured, DevMode must not bypass JWT verification.
	strictWithDev := NewClerkMiddleware(ClerkConfig{
		SecretKey: "sk_live_configured",
		DevMode:   true,
	})
	strictHandler := strictWithDev.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	rrStrictNoTok := httptest.NewRecorder()
	strictHandler.ServeHTTP(rrStrictNoTok, httptest.NewRequest(http.MethodGet, "/api/state", nil))
	if rrStrictNoTok.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 when SecretKey is configured even with DevMode true, got %d", rrStrictNoTok.Code)
	}
}

func TestClerkMiddleware_FailClosedWithoutSecretOrDevMode(t *testing.T) {
	middleware := NewClerkMiddleware(ClerkConfig{
		SecretKey: "",
		DevMode:   false,
	})

	handler := middleware.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))

	// Missing token must be rejected when DevMode is false even if SecretKey is empty.
	reqNoToken := httptest.NewRequest(http.MethodGet, "/api/state", nil)
	rrNoToken := httptest.NewRecorder()
	handler.ServeHTTP(rrNoToken, reqNoToken)
	if rrNoToken.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 Unauthorized when SecretKey empty and DevMode false, got %d", rrNoToken.Code)
	}

	// Forged unsigned JWT with valid-looking base64 claims must also be rejected.
	forged := createUnsignedJWT(map[string]interface{}{
		"sub":   "user_attacker",
		"sid":   "sess_forged",
		"email": "attacker@evil.test",
		"exp":   time.Now().Add(1 * time.Hour).Unix(),
	})
	reqForged := httptest.NewRequest(http.MethodGet, "/api/state", nil)
	reqForged.Header.Set("Authorization", "Bearer "+forged)
	rrForged := httptest.NewRecorder()
	handler.ServeHTTP(rrForged, reqForged)
	if rrForged.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 Unauthorized for forged JWT with empty SecretKey, got %d", rrForged.Code)
	}
}

func TestClerkMiddleware_ProtectedEndpoint_MissingToken(t *testing.T) {
	middleware := NewClerkMiddleware(ClerkConfig{
		SecretKey: "sk_live_dummy",
		DevMode:   false,
	})

	handler := middleware.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))

	req := httptest.NewRequest(http.MethodGet, "/api/state", nil)
	rr := httptest.NewRecorder()
	handler.ServeHTTP(rr, req)

	if rr.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 Unauthorized for missing token, got %d", rr.Code)
	}
}

func TestClerkMiddleware_RejectsForgedOrInvalidTokens(t *testing.T) {
	privKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate RSA key: %v", err)
	}
	otherKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate other RSA key: %v", err)
	}

	jwksSrv := startTestJWKSServer(t, "kid-valid", &privKey.PublicKey)
	defer jwksSrv.Close()

	middleware := NewClerkMiddleware(ClerkConfig{
		SecretKey: "sk_test_real_secret",
		JWKSURL:   jwksSrv.URL,
		DevMode:   false,
	})

	handler := middleware.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))

	cases := []struct {
		name  string
		token string
	}{
		{
			name: "unsigned alg=none JWT with valid claims",
			token: createUnsignedJWT(map[string]interface{}{
				"iss": "https://clerk.otto.dev",
				"sub": "user_forged",
				"exp": time.Now().Add(1 * time.Hour).Unix(),
			}),
		},
		{
			name: "signed with wrong RSA private key",
			token: signRS256JWT(t, otherKey, "kid-valid", map[string]interface{}{
				"iss": "https://clerk.otto.dev",
				"sub": "user_forged",
				"exp": time.Now().Add(1 * time.Hour).Unix(),
			}),
		},
		{
			name: "expired signed JWT",
			token: signRS256JWT(t, privKey, "kid-valid", map[string]interface{}{
				"iss": "https://clerk.otto.dev",
				"sub": "user_expired",
				"exp": time.Now().Add(-5 * time.Minute).Unix(),
			}),
		},
		{
			name: "missing subject claim",
			token: signRS256JWT(t, privKey, "kid-valid", map[string]interface{}{
				"iss": "https://clerk.otto.dev",
				"exp": time.Now().Add(1 * time.Hour).Unix(),
			}),
		},
		{
			name: "missing expiration claim",
			token: signRS256JWT(t, privKey, "kid-valid", map[string]interface{}{
				"iss": "https://clerk.otto.dev",
				"sub": "user_no_exp",
			}),
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodGet, "/api/state", nil)
			req.Header.Set("Authorization", "Bearer "+tc.token)
			rr := httptest.NewRecorder()
			handler.ServeHTTP(rr, req)

			if rr.Code != http.StatusUnauthorized {
				t.Fatalf("expected 401 Unauthorized for %s, got %d: %s", tc.name, rr.Code, rr.Body.String())
			}
		})
	}
}

func TestClerkMiddleware_ProtectedEndpoint_ValidSignedToken(t *testing.T) {
	privKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("generate RSA key: %v", err)
	}

	jwksSrv := startTestJWKSServer(t, "kid-1", &privKey.PublicKey)
	defer jwksSrv.Close()

	middleware := NewClerkMiddleware(ClerkConfig{
		SecretKey: "sk_test_real_secret",
		JWKSURL:   jwksSrv.URL,
		DevMode:   false,
	})

	token := signRS256JWT(t, privKey, "kid-1", map[string]interface{}{
		"iss":      "https://clerk.otto.dev",
		"sub":      "user_test_99",
		"sid":      "sess_12345",
		"email":    "test@otto.dev",
		"username": "otto-user",
		"exp":      time.Now().Add(1 * time.Hour).Unix(),
	})

	var userGot *UserClaims
	handler := middleware.Middleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		user, ok := UserFromContext(r.Context())
		if ok {
			userGot = user
		}
		w.WriteHeader(http.StatusOK)
	}))

	req := httptest.NewRequest(http.MethodGet, "/api/state", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rr := httptest.NewRecorder()
	handler.ServeHTTP(rr, req)

	if rr.Code != http.StatusOK {
		t.Fatalf("expected 200 OK for valid signed token, got %d: %s", rr.Code, rr.Body.String())
	}
	if userGot == nil || userGot.UserID != "user_test_99" {
		t.Fatalf("expected user claims populated with user_test_99, got %+v", userGot)
	}
	if userGot.SessionID != "sess_12345" {
		t.Fatalf("expected session sess_12345, got %s", userGot.SessionID)
	}
	if userGot.Email != "test@otto.dev" {
		t.Fatalf("expected email test@otto.dev, got %s", userGot.Email)
	}
}
