//go:build windows

package main

import (
	"os/exec"
	"strings"
	"syscall"
)

// detectDecoder chooses the lowest-latency, most reliable HEVC 4:4:4 decoder for the host GPU.
// - NVIDIA GPUs use hardware NVDEC 4:4:4.
// - Intel, AMD, and other hosts default to 4-thread zero-frame-delay slice-threaded CPU decode
//   (~2.5ms/frame via HEVC WPP, ~1.8x faster than Intel oneVPL hevc_qsv system-memory transfer
//   and immune to GPU 4:4:4 driver quirks). Users can still select --decoder=qsv explicitly.
func detectDecoder() string {
	cmd := exec.Command(
		"reg.exe", "query",
		`HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}`,
		"/s", "/v", "DriverDesc",
	)
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: createNoWindow}
	out, err := cmd.Output()
	if err != nil {
		return "cpu"
	}
	lower := strings.ToLower(string(out))
	if strings.Contains(lower, "nvidia") {
		return "nvdec"
	}
	return "cpu"
}

func decoderArgs(mode string) []string {
	switch strings.ToLower(strings.TrimSpace(mode)) {
	case "qsv":
		return []string{
			"--vd=hevc_qsv",
			"--vd-lavc-o=async_depth=1",
			"--hwdec=no",
			"--gpu-api=d3d11",
			"--d3d11-sync-interval=1",
		}
	case "nvdec":
		return []string{
			"--hwdec=nvdec",
			"--vd-lavc-threads=1",
			"--gpu-api=d3d11",
			"--d3d11-sync-interval=1",
		}
	case "vulkan":
		// Caution: Intel Windows drivers may output green frames on HEVC 4:4:4 over Vulkan Video.
		return []string{
			"--hwdec=vulkan",
			"--vd-lavc-threads=1",
			"--gpu-api=vulkan",
			"--vulkan-swap-mode=mailbox",
		}
	default: // "cpu" — zero-frame-delay slice-threaded software decode, works on every GPU
		return []string{
			"--hwdec=no",
			"--vd-lavc-threads=4",
			"--vd-lavc-o=thread_type=slice",
			"--gpu-api=d3d11",
			"--d3d11-sync-interval=1",
		}
	}
}
