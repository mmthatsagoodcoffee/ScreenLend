//go:build windows

package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"time"
)

type ghRelease struct {
	Assets []struct {
		Name               string `json:"name"`
		BrowserDownloadURL string `json:"browser_download_url"`
	} `json:"assets"`
}

// ensureMPV verifies that .\mpv\mpv.exe exists beside chromabridge-win.exe.
// If missing (e.g., user downloaded only the single Windows executable from GitHub Releases),
// it automatically fetches and extracts the latest portable mpv-x86_64 archive using Go HTTP + built-in tar.exe.
func ensureMPV(dir string) (string, error) {
	mpvDir := filepath.Join(dir, "mpv")
	mpvExe := filepath.Join(mpvDir, "mpv.exe")
	if _, err := os.Stat(mpvExe); err == nil {
		return mpvExe, nil
	}

	if err := os.MkdirAll(mpvDir, 0755); err != nil {
		return "", err
	}

	client := &http.Client{Timeout: 5 * time.Minute}
	req, err := http.NewRequest("GET", "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest", nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("User-Agent", "ChromaBridge")

	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("fetch mpv release metadata: %w", err)
	}
	defer resp.Body.Close()

	var rel ghRelease
	if err := json.NewDecoder(resp.Body).Decode(&rel); err != nil {
		return "", fmt.Errorf("decode mpv release metadata: %w", err)
	}

	rePrimary := regexp.MustCompile(`^mpv-x86_64-\d+.*\.7z$`)
	var downloadURL string
	for _, a := range rel.Assets {
		if rePrimary.MatchString(a.Name) && !strings.Contains(a.Name, "v3") {
			downloadURL = a.BrowserDownloadURL
			break
		}
	}
	if downloadURL == "" {
		for _, a := range rel.Assets {
			if strings.HasPrefix(a.Name, "mpv-x86_64-") && strings.HasSuffix(a.Name, ".7z") {
				downloadURL = a.BrowserDownloadURL
				break
			}
		}
	}
	if downloadURL == "" {
		return "", fmt.Errorf("could not locate mpv-x86_64 .7z asset")
	}

	archivePath := filepath.Join(dir, "mpv.7z")
	dlResp, err := client.Get(downloadURL)
	if err != nil {
		return "", fmt.Errorf("download mpv archive: %w", err)
	}
	defer dlResp.Body.Close()

	outFile, err := os.Create(archivePath)
	if err != nil {
		return "", err
	}
	_, copyErr := io.Copy(outFile, dlResp.Body)
	_ = outFile.Close()
	if copyErr != nil {
		_ = os.Remove(archivePath)
		return "", fmt.Errorf("write mpv archive: %w", copyErr)
	}

	cmd := exec.Command("tar.exe", "-xf", archivePath, "-C", mpvDir)
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: createNoWindow}
	extractErr := cmd.Run()
	_ = os.Remove(archivePath)
	if extractErr != nil {
		return "", fmt.Errorf("extract mpv archive: %w", extractErr)
	}

	if _, err := os.Stat(mpvExe); err != nil {
		return "", fmt.Errorf("mpv.exe missing after extraction")
	}
	return mpvExe, nil
}
