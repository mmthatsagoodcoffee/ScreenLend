//go:build windows

package main

import (
	"errors"
	"flag"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

const (
	esContinuous      = 0x80000000
	esSystemRequired  = 0x00000001
	esDisplayRequired = 0x00000002
	createNoWindow    = 0x08000000
	userQuitExitCode  = 42
)

const mpvInputConf = `# ChromaBridge Windows Receiver Hotkeys
# Intentional exit (stops supervisor without auto-reconnecting)
Ctrl+Alt+q quit 42
CLOSE_WIN quit 42
# Toggle fullscreen / windowed
Ctrl+Alt+f cycle fullscreen
# Minimize to Windows desktop without disconnecting
Ctrl+Alt+m cycle window-minimized
`

func keepAwake() {
	kernel32 := syscall.NewLazyDLL("kernel32.dll")
	proc := kernel32.NewProc("SetThreadExecutionState")
	_, _, _ = proc.Call(uintptr(esContinuous | esSystemRequired | esDisplayRequired))
}

func readTrimmedFile(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}

func resolveHost(dir, flagHost string) string {
	if h := strings.TrimSpace(flagHost); h != "" {
		return h
	}
	if h := readTrimmedFile(filepath.Join(dir, "host.txt")); h != "" {
		return h
	}
	return "127.0.0.1"
}

func resolveDecoder(dir, flagDec string) string {
	d := strings.TrimSpace(flagDec)
	if d == "" || d == "auto" {
		if f := readTrimmedFile(filepath.Join(dir, "decoder.txt")); f != "" && f != "auto" {
			return f
		}
		return detectDecoder()
	}
	return d
}

func ensureInputConf(dir string) string {
	p := filepath.Join(dir, "input.conf")
	_ = os.WriteFile(p, []byte(mpvInputConf), 0644)
	return p
}

func waitTCP(addr string) {
	for {
		c, err := net.DialTimeout("tcp", addr, 1500*time.Millisecond)
		if err == nil {
			_ = c.Close()
			return
		}
		time.Sleep(500 * time.Millisecond)
	}
}

func main() {
	hostFlag := flag.String("host", "", "Mac sender LAN IPv4 (defaults to host.txt)")
	portFlag := flag.Int("port", 48100, "Mac sender TCP port")
	decoderFlag := flag.String("decoder", "auto", "HEVC 4:4:4 decoder: auto|qsv|nvdec|cpu|vulkan")
	screenFlag := flag.Int("screen", -1, "Target Windows monitor index for fullscreen (-1 = primary)")
	windowedFlag := flag.Bool("windowed", false, "Run in a normal window instead of borderless fullscreen")
	flag.Parse()

	exePath, err := os.Executable()
	if err != nil {
		os.Exit(1)
	}
	dir := filepath.Dir(exePath)
	mpvPath, err := ensureMPV(dir)
	if err != nil {
		_ = os.WriteFile(filepath.Join(dir, "bootstrap-error.log"), []byte(err.Error()+"\n"), 0644)
		os.Exit(1)
	}
	logPath := filepath.Join(dir, "mpv.log")
	inputConfPath := ensureInputConf(dir)

	keepAwake()

	for {
		host := resolveHost(dir, *hostFlag)
		dec := resolveDecoder(dir, *decoderFlag)
		addr := fmt.Sprintf("%s:%d", host, *portFlag)
		waitTCP(addr)

		args := []string{
			"--no-config",
			"--profile=low-latency",
			"--untimed",
			"--no-cache",
			"--stream-buffer-size=4k",
			"--demuxer-readahead-secs=0",
			"--demuxer-max-bytes=64KiB",
			"--demuxer-max-back-bytes=0",
			"--demuxer-lavf-format=hevc",
			"--demuxer-lavf-o=probesize=4096,analyzeduration=0,fflags=nobuffer+flush_packets",
			"--vo=gpu",
			"--gpu-dumb-mode=yes",
			"--dither-depth=no",
			"--swapchain-depth=2",
			"--video-latency-hacks=yes",
			"--no-osc",
			"--no-osd-bar",
			"--no-input-default-bindings",
			"--input-conf=" + inputConfPath,
			"--cursor-autohide=always",
			"--background-color=#000000",
			"--title=ChromaBridge",
			"--msg-level=all=info,vd=v,vo=v",
			"--log-file=" + logPath,
		}
		args = append(args, decoderArgs(dec)...)

		if !*windowedFlag {
			args = append(args, "--fs", "--no-border", "--ontop", "--focus-on=all")
			if *screenFlag >= 0 {
				args = append(args, fmt.Sprintf("--fs-screen=%d", *screenFlag))
			}
		}
		args = append(args, "tcp://"+addr)

		cmd := exec.Command(mpvPath, args...)
		cmd.Dir = dir
		cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: createNoWindow}
		runErr := cmd.Run()

		// Exit cleanly when the user intentionally pressed Alt+F4 or Ctrl+Alt+Q (mpv quit 42).
		var exitErr *exec.ExitError
		if errors.As(runErr, &exitErr) && exitErr.ExitCode() == userQuitExitCode {
			return
		}

		time.Sleep(800 * time.Millisecond)
	}
}
