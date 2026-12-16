// certprep builds a private candidate store without modifying either input.
package main

import (
	"bytes"
	"crypto/md5"
	"crypto/sha256"
	"crypto/x509"
	"encoding/binary"
	"encoding/pem"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
)

const maxCertificate = 1 << 20

var certName = regexp.MustCompile("^[0-9a-fA-F]{8}\\.[0-9]+$")

func readInput(path string) ([]byte, error) {
	fd, err := syscall.Open(path, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, err
	}
	f := os.NewFile(uintptr(fd), path)
	defer f.Close()
	st, err := f.Stat()
	if err != nil || !st.Mode().IsRegular() {
		return nil, fmt.Errorf("not a regular file")
	}
	b, err := io.ReadAll(io.LimitReader(f, maxCertificate+1))
	if len(b) > maxCertificate {
		return nil, fmt.Errorf("certificate is too large")
	}
	return b, err
}

func parse(b []byte, androidDetails bool) (*x509.Certificate, error) {
	trim := bytes.TrimSpace(b)
	if bytes.HasPrefix(trim, []byte("-----BEGIN CERTIFICATE-----")) {
		block, rest := pem.Decode(trim)
		if block == nil || block.Type != "CERTIFICATE" || len(block.Headers) != 0 ||
			bytes.Count(trim, []byte("-----BEGIN ")) != 1 {
			return nil, fmt.Errorf("expected exactly one certificate")
		}
		rest = bytes.TrimSpace(rest)
		if len(rest) != 0 && (!androidDetails ||
			(!bytes.HasPrefix(rest, []byte("Certificate:\n")) &&
				!bytes.HasPrefix(rest, []byte("Certificate:\r\n"))) ||
			bytes.Contains(rest, []byte("-----END "))) {
			return nil, fmt.Errorf("unexpected text after certificate")
		}
		b = block.Bytes
	}
	return x509.ParseCertificate(b)
}

func subjectHash(cert *x509.Certificate) string {
	// Android's X509_NAME_hash_old is the little-endian first word of MD5 over DER subject.
	sum := md5.Sum(cert.RawSubject)
	return fmt.Sprintf("%08x", binary.LittleEndian.Uint32(sum[:4]))
}

func prepare(system, input, out, manifest string) error {
	user, err := os.ReadDir(input)
	if err != nil {
		return fmt.Errorf("read custom certificate directory: %w", err)
	}
	var custom []*x509.Certificate
	for _, entry := range user {
		name := entry.Name()
		ext := strings.ToLower(filepath.Ext(name))
		if !certName.MatchString(name) && ext != ".pem" && ext != ".crt" {
			continue
		}
		b, err := readInput(filepath.Join(input, name))
		if err != nil {
			return fmt.Errorf("cannot read custom CA %q: %w", name, err)
		}
		cert, err := parse(b, certName.MatchString(name))
		if err != nil || !cert.IsCA ||
			(cert.KeyUsage != 0 && cert.KeyUsage&x509.KeyUsageCertSign == 0) {
			return fmt.Errorf("invalid custom CA %q (expected one PEM or DER CA certificate)", name)
		}
		custom = append(custom, cert)
	}
	// Empty input still needs a validated stock copy for the first hot reload.
	entries, err := os.ReadDir(system)
	if err != nil {
		return fmt.Errorf("read original system certificate store: %w", err)
	}
	occupied := make(map[string]bool)
	known := make(map[[sha256.Size]byte]bool)
	systemCount := 0
	for _, entry := range entries {
		name := entry.Name()
		b, err := readInput(filepath.Join(system, name))
		if err != nil {
			return fmt.Errorf("preserve original system entry %q: %w", name, err)
		}
		if certName.MatchString(name) {
			original, err := parse(b, true)
			// Preserve stock entries byte-for-byte even when this parser cannot read one.
			if err == nil {
				known[sha256.Sum256(original.Raw)] = true
				if original.IsCA {
					systemCount++
				}
			}
		}
		if err := os.WriteFile(filepath.Join(out, name), b, 0644); err != nil {
			return err
		}
		occupied[name] = true
	}
	if len(known) == 0 {
		return fmt.Errorf("original system certificate store is empty")
	}
	var records strings.Builder
	for _, cert := range custom {
		id := sha256.Sum256(cert.Raw)
		if known[id] {
			continue
		}
		hash := subjectHash(cert)
		var name string
		for n := 0; ; n++ {
			name = fmt.Sprintf("%s.%d", hash, n)
			if !occupied[name] {
				break
			}
		}
		pemBytes := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: cert.Raw})
		if err := os.WriteFile(filepath.Join(out, name), pemBytes, 0644); err != nil {
			return err
		}
		occupied[name], known[id] = true, true
		fmt.Fprintf(&records, "%x %s\n", sha256.Sum256(pemBytes), name)
	}
	if err := os.WriteFile(manifest, []byte(records.String()), 0600); err != nil {
		return err
	}
	// Report only parsed stock CA entries, not unrelated files copied alongside them.
	_, err = fmt.Println(systemCount)
	return err
}

// A shell existence test also returns false for permission and lookup errors.
// Only a missing or successfully enumerated empty APEX permits the legacy store.
func selectStore(apex, legacy string) (string, error) {
	if _, err := os.Lstat(apex); os.IsNotExist(err) {
		return legacy, nil
	} else if err != nil {
		return "", err
	}
	entries, err := os.ReadDir(apex)
	if err != nil {
		return "", err
	}
	if len(entries) == 0 {
		return legacy, nil
	}
	return apex, nil
}

func main() {
	if len(os.Args) == 4 && os.Args[1] == "--select-store" {
		store, err := selectStore(os.Args[2], os.Args[3])
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		fmt.Println(store)
		return
	}
	if len(os.Args) != 5 {
		fmt.Fprintln(os.Stderr, "usage: certprep ORIGINAL INPUT STAGING MANIFEST")
		os.Exit(2)
	}
	if err := prepare(os.Args[1], os.Args[2], os.Args[3], os.Args[4]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
