package auth

import (
	"context"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/clerk/clerk-sdk-go/v2"
	"github.com/clerk/clerk-sdk-go/v2/jwt"
)

// JWK represents a JSON Web Key from Clerk's JWKS endpoint.
type JWK struct {
	Kty string `json:"kty"`
	Use string `json:"use"`
	Kid string `json:"kid"`
	Alg string `json:"alg"`
	N   string `json:"n"`
	E   string `json:"e"`
}

// JWKSResponse represents the keys payload from Clerk.
type JWKSResponse struct {
	Keys []JWK `json:"keys"`
}

// KeyCache provides thread-safe in-memory caching of public keys.
type KeyCache struct {
	mu        sync.RWMutex
	keys      map[string]*rsa.PublicKey
	jwks      map[string]*clerk.JSONWebKey
	fetchedAt time.Time
	ttl       time.Duration
	jwksURL   string
	secretKey string
	client    *http.Client
}

// NewKeyCache constructs a KeyCache with an expiration TTL.
func NewKeyCache(jwksURL string, ttl time.Duration) *KeyCache {
	return newKeyCacheWithSecret(jwksURL, "", ttl)
}

func newKeyCacheWithSecret(jwksURL, secretKey string, ttl time.Duration) *KeyCache {
	if ttl <= 0 {
		ttl = 1 * time.Hour
	}
	return &KeyCache{
		keys:      make(map[string]*rsa.PublicKey),
		jwks:      make(map[string]*clerk.JSONWebKey),
		ttl:       ttl,
		jwksURL:   jwksURL,
		secretKey: secretKey,
		client:    &http.Client{Timeout: 10 * time.Second},
	}
}

// GetKey retrieves a public key by key ID, refreshing the cache if missing or expired.
func (c *KeyCache) GetKey(kid string) (*rsa.PublicKey, error) {
	jwk, err := c.getJWK(context.Background(), kid)
	if err != nil {
		return nil, err
	}
	rsaKey, ok := jwk.Key.(*rsa.PublicKey)
	if !ok || rsaKey == nil {
		return nil, fmt.Errorf("cached key %q is not an RSA public key", kid)
	}
	return rsaKey, nil
}

func (c *KeyCache) getJWK(ctx context.Context, kid string) (*clerk.JSONWebKey, error) {
	if strings.TrimSpace(kid) == "" {
		return nil, errors.New("missing JWT key ID (kid) header")
	}

	c.mu.RLock()
	if time.Since(c.fetchedAt) < c.ttl {
		if jwk, ok := c.jwks[kid]; ok {
			c.mu.RUnlock()
			return jwk, nil
		}
	}
	c.mu.RUnlock()

	c.mu.Lock()
	defer c.mu.Unlock()

	if time.Since(c.fetchedAt) < c.ttl {
		if jwk, ok := c.jwks[kid]; ok {
			return jwk, nil
		}
	}

	if err := c.refreshLocked(ctx); err != nil {
		return nil, err
	}

	if jwk, ok := c.jwks[kid]; ok {
		return jwk, nil
	}

	return nil, fmt.Errorf("public key with kid %q not found in JWKS", kid)
}

func (c *KeyCache) refreshLocked(ctx context.Context) error {
	if c.jwksURL == "" {
		return errors.New("no JWKS URL configured")
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.jwksURL, nil)
	if err != nil {
		return fmt.Errorf("failed to build JWKS request: %w", err)
	}
	if c.secretKey != "" && strings.Contains(c.jwksURL, "api.clerk.com") {
		req.Header.Set("Authorization", "Bearer "+c.secretKey)
	}

	resp, err := c.client.Do(req)
	if err != nil {
		return fmt.Errorf("failed to fetch JWKS: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
		return fmt.Errorf("failed to fetch JWKS: status %d: %s", resp.StatusCode, string(body))
	}

	var jwks JWKSResponse
	if err := json.NewDecoder(resp.Body).Decode(&jwks); err != nil {
		return fmt.Errorf("failed to decode JWKS payload: %w", err)
	}

	newKeys := make(map[string]*rsa.PublicKey)
	newJWKs := make(map[string]*clerk.JSONWebKey)
	for _, jwk := range jwks.Keys {
		if jwk.Kty != "RSA" || jwk.N == "" || jwk.E == "" || jwk.Kid == "" {
			continue
		}
		pubKey, err := parseRSAPublicKey(jwk.N, jwk.E)
		if err != nil {
			continue
		}
		alg := jwk.Alg
		if alg == "" {
			alg = "RS256"
		}
		newKeys[jwk.Kid] = pubKey
		newJWKs[jwk.Kid] = &clerk.JSONWebKey{
			Key:       pubKey,
			KeyID:     jwk.Kid,
			Algorithm: alg,
			Use:       jwk.Use,
		}
	}

	c.keys = newKeys
	c.jwks = newJWKs
	c.fetchedAt = time.Now()
	return nil
}

func parseRSAPublicKey(nStr, eStr string) (*rsa.PublicKey, error) {
	nBytes, err := base64.RawURLEncoding.DecodeString(nStr)
	if err != nil {
		return nil, fmt.Errorf("decode modulus: %w", err)
	}
	eBytes, err := base64.RawURLEncoding.DecodeString(eStr)
	if err != nil {
		return nil, fmt.Errorf("decode exponent: %w", err)
	}

	n := new(big.Int).SetBytes(nBytes)
	var e int
	for _, b := range eBytes {
		e = (e << 8) | int(b)
	}
	if n.Sign() <= 0 || e <= 1 {
		return nil, errors.New("invalid RSA public key parameters")
	}

	return &rsa.PublicKey{
		N: n,
		E: e,
	}, nil
}

// ClerkConfig holds parameters for Clerk authentication.
type ClerkConfig struct {
	SecretKey string
	JWKSURL   string
	DevMode   bool
}

// ClerkMiddleware authenticates requests against Clerk JWT tokens.
type ClerkMiddleware struct {
	config   ClerkConfig
	keyCache *KeyCache
}

// NewClerkMiddleware creates a configured middleware instance.
func NewClerkMiddleware(cfg ClerkConfig) *ClerkMiddleware {
	if cfg.SecretKey != "" {
		clerk.SetKey(cfg.SecretKey)
	}
	jwksURL := cfg.JWKSURL
	if jwksURL == "" && cfg.SecretKey != "" {
		jwksURL = "https://api.clerk.com/v1/jwks"
	}

	return &ClerkMiddleware{
		config:   cfg,
		keyCache: newKeyCacheWithSecret(jwksURL, cfg.SecretKey, 1*time.Hour),
	}
}

func isPublicPath(path string) bool {
	return path == "/api/health" || path == "/healthz" || path == "/api/health/ready" || path == "/"
}

func localDevClaims(rawToken string) *UserClaims {
	if rawToken == "" {
		rawToken = "dev-token"
	}
	return &UserClaims{
		UserID:    "user_dev_local",
		SessionID: "sess_dev_local",
		Email:     "developer@otto.local",
		Username:  "otto-dev",
		Metadata:  map[string]interface{}{"role": "admin", "dev_mode": true},
		RawToken:  rawToken,
	}
}

// Middleware returns an HTTP middleware handler for Clerk authentication.
func (m *ClerkMiddleware) Middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Preflight CORS checks are public
		if r.Method == http.MethodOptions {
			next.ServeHTTP(w, r)
			return
		}

		// Public health check endpoints
		if isPublicPath(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}

		rawToken := extractBearerToken(r)
		if rawToken == "" {
			// Explicit dev-mode opt-in only applies when no Clerk secret key is configured.
			if m.config.DevMode && m.config.SecretKey == "" {
				ctx := WithUser(r.Context(), localDevClaims("dev-token"))
				next.ServeHTTP(w, r.WithContext(ctx))
				return
			}

			writeJSONError(w, http.StatusUnauthorized, "Missing Authorization Bearer token")
			return
		}

		claims, err := m.verifyToken(r.Context(), rawToken)
		if err != nil {
			writeJSONError(w, http.StatusUnauthorized, fmt.Sprintf("Invalid or expired session token: %v", err))
			return
		}

		ctx := WithUser(r.Context(), claims)
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

func extractBearerToken(r *http.Request) string {
	authHeader := r.Header.Get("Authorization")
	if authHeader != "" {
		parts := strings.SplitN(authHeader, " ", 2)
		if len(parts) == 2 && strings.EqualFold(parts[0], "Bearer") {
			return strings.TrimSpace(parts[1])
		}
	}

	// Fallback to __session cookie commonly used by Clerk web apps
	if cookie, err := r.Cookie("__session"); err == nil && cookie.Value != "" {
		return cookie.Value
	}

	return ""
}

type customClerkClaims struct {
	Email    string                 `json:"email"`
	Username string                 `json:"username"`
	Metadata map[string]interface{} `json:"metadata"`
	UserMeta map[string]interface{} `json:"user_metadata"`
}

// verifyToken cryptographically verifies Clerk JWT tokens using JWKS and jwt.Verify.
func (m *ClerkMiddleware) verifyToken(ctx context.Context, rawToken string) (*UserClaims, error) {
	if m.config.SecretKey == "" {
		if m.config.DevMode {
			return localDevClaims(rawToken), nil
		}
		return nil, errors.New("clerk secret key is not configured")
	}

	// Decode header only to locate the signing key ID; never trust unverified claims.
	unverified, err := jwt.Decode(ctx, &jwt.DecodeParams{Token: rawToken})
	if err != nil {
		return nil, fmt.Errorf("malformed JWT: %w", err)
	}

	jwk, err := m.keyCache.getJWK(ctx, unverified.KeyID)
	if err != nil {
		return nil, fmt.Errorf("failed to resolve signing key: %w", err)
	}

	verifiedClaims, err := jwt.Verify(ctx, &jwt.VerifyParams{
		Token: rawToken,
		JWK:   jwk,
		CustomClaimsConstructor: func(_ context.Context) any {
			return &customClerkClaims{}
		},
	})
	if err != nil || verifiedClaims == nil {
		return nil, fmt.Errorf("JWT signature verification failed: %w", err)
	}

	if strings.TrimSpace(verifiedClaims.Subject) == "" {
		return nil, errors.New("token missing subject claim")
	}
	if verifiedClaims.Expiry == nil {
		return nil, errors.New("token missing expiration claim")
	}
	if time.Now().Unix() > *verifiedClaims.Expiry {
		return nil, errors.New("token has expired")
	}

	userClaims := &UserClaims{
		UserID:    verifiedClaims.Subject,
		SessionID: verifiedClaims.SessionID,
		RawToken:  rawToken,
	}
	if custom, ok := verifiedClaims.Custom.(*customClerkClaims); ok && custom != nil {
		userClaims.Email = custom.Email
		userClaims.Username = custom.Username
		if custom.Metadata != nil {
			userClaims.Metadata = custom.Metadata
		} else {
			userClaims.Metadata = custom.UserMeta
		}
	}

	return userClaims, nil
}

func writeJSONError(w http.ResponseWriter, status int, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]interface{}{
		"error":  message,
		"status": status,
	})
}
