package main

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	maxEncodedFrameBytes = 4 * 1024 * 1024
	maxVideoWidth        = 1920
	maxVideoHeight       = 1080
)

type RawFrame struct {
	Width  int
	Height int
	Pixels []byte
}

type VideoDecoder struct {
	cmd     *exec.Cmd
	stdin   io.WriteCloser
	cancel  context.CancelFunc
	done    chan struct{}
	width   int
	height  int
	session *VisionSession

	mu     sync.Mutex
	closed bool
}

func findFFmpeg() (string, error) {
	candidates := make([]string, 0, 16)

	if configured := strings.TrimSpace(
		strings.Trim(os.Getenv("FFMPEG_PATH"), `"`),
	); configured != "" {
		candidates = append(
			candidates,
			configured,
			filepath.Join(configured, "ffmpeg.exe"),
		)
	}

	if path, err := exec.LookPath("ffmpeg"); err == nil {
		candidates = append(candidates, path)
	}

	if path, err := exec.LookPath("ffmpeg.exe"); err == nil {
		candidates = append(candidates, path)
	}

	local := os.Getenv("LOCALAPPDATA")

	if local != "" {
		candidates = append(
			candidates,
			filepath.Join(
				local, "Microsoft", "WinGet", "Links", "ffmpeg.exe",
			),
			filepath.Join(
				local, "Microsoft", "WindowsApps", "ffmpeg.exe",
			),
		)

		packages := filepath.Join(
			local, "Microsoft", "WinGet", "Packages",
		)

		roots, _ := filepath.Glob(
			filepath.Join(packages, "Gyan.FFmpeg*"),
		)

		for _, root := range roots {
			_ = filepath.WalkDir(
				root,
				func(
					path string,
					entry os.DirEntry,
					err error,
				) error {
					if err != nil {
						return nil
					}

					rel, relErr := filepath.Rel(root, path)
					if relErr != nil {
						return nil
					}

					depth := strings.Count(
						rel,
						string(os.PathSeparator),
					)

					if entry.IsDir() && depth > 6 {
						return filepath.SkipDir
					}

					if !entry.IsDir() &&
						strings.EqualFold(
							entry.Name(),
							"ffmpeg.exe",
						) {
						candidates = append(candidates, path)
					}

					return nil
				},
			)
		}
	}

	for _, path := range candidates {
		info, err := os.Stat(path)
		if err != nil || info.IsDir() {
			continue
		}

		full, err := filepath.Abs(path)
		if err != nil {
			continue
		}

		ctx, cancel := context.WithTimeout(
			context.Background(),
			5*time.Second,
		)

		err = exec.CommandContext(
			ctx,
			full,
			"-version",
		).Run()

		cancel()

		if err == nil {
			return full, nil
		}
	}

	return "", fmt.Errorf(
		"ffmpeg executable not found in FFMPEG_PATH, PATH or WinGet packages",
	)
}

func startVideoDecoder(
	width, height uint16,
	session *VisionSession,
) (*VideoDecoder, error) {
	if width == 0 ||
		height == 0 ||
		width > maxVideoWidth ||
		height > maxVideoHeight {
		return nil, errors.New("invalid video dimensions")
	}

	select {
	case decoderSlots <- struct{}{}:
	default:
		return nil, errors.New("decoder capacity reached")
	}

	release := true

	defer func() {
		if release {
			<-decoderSlots
		}
	}()

	ffmpegPath, err := findFFmpeg()
	if err != nil {
		return nil, err
	}

	fmt.Println("Using FFmpeg:", ffmpegPath)

	ctx, cancel := context.WithCancel(
		context.Background(),
	)

	cmd := exec.CommandContext(
		ctx,
		ffmpegPath,
		"-hide_banner",
		"-loglevel", "warning",
		"-threads", "2",
		"-f", "ivf",
		"-i", "pipe:0",
		"-an",
		"-vf", "fps=8",
		"-pix_fmt", "bgr24",
		"-f", "rawvideo",
		"pipe:1",
	)

	cmd.Stderr = os.Stderr

	stdin, err := cmd.StdinPipe()
	if err != nil {
		cancel()
		return nil, err
	}

	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		cancel()
		return nil, err
	}

	if err := cmd.Start(); err != nil {
		_ = stdin.Close()
		cancel()
		return nil, fmt.Errorf(
			"failed to start FFmpeg: %w",
			err,
		)
	}

	d := &VideoDecoder{
		cmd:     cmd,
		stdin:   stdin,
		cancel:  cancel,
		done:    make(chan struct{}),
		width:   int(width),
		height:  int(height),
		session: session,
	}

	release = false
	go d.readFrames(stdout)

	header := make([]byte, 32)

	copy(header[0:4], "DKIF")
	binary.LittleEndian.PutUint16(header[6:8], 32)
	copy(header[8:12], "VP80")

	binary.LittleEndian.PutUint16(
		header[12:14],
		width,
	)
	binary.LittleEndian.PutUint16(
		header[14:16],
		height,
	)

	binary.LittleEndian.PutUint32(
		header[16:20],
		90000,
	)
	binary.LittleEndian.PutUint32(
		header[20:24],
		1,
	)

	if _, err := stdin.Write(header); err != nil {
		d.Close()
		return nil, fmt.Errorf(
			"failed to write IVF header: %w",
			err,
		)
	}

	fmt.Printf(
		"Raw video decoder started: %dx%d\n",
		width,
		height,
	)

	return d, nil
}

func (d *VideoDecoder) WriteFrame(
	frame []byte,
	timestamp uint64,
) error {
	if len(frame) == 0 ||
		len(frame) > maxEncodedFrameBytes {
		return errors.New("invalid encoded frame size")
	}

	d.mu.Lock()
	defer d.mu.Unlock()

	if d.closed {
		return errors.New("decoder is closed")
	}

	header := make([]byte, 12)

	binary.LittleEndian.PutUint32(
		header[0:4],
		uint32(len(frame)),
	)
	binary.LittleEndian.PutUint64(
		header[4:12],
		timestamp,
	)

	if _, err := d.stdin.Write(header); err != nil {
		return fmt.Errorf(
			"IVF frame header write: %w",
			err,
		)
	}

	if _, err := d.stdin.Write(frame); err != nil {
		return fmt.Errorf(
			"VP8 frame write: %w",
			err,
		)
	}

	return nil
}

func (d *VideoDecoder) readFrames(output io.Reader) {
	defer close(d.done)

	frameSize := d.width * d.height * 3

	count := 0
	selectedCount := 0

	selector := NewFrameSelector()
	aiPipeline := NewAIPipeline(
		d.session.publishDetections,
	)
	scenePipeline := NewScenePipeline(
		d.session.ctx,
		d.session.publishSceneObservation,
	)

	defer aiPipeline.Stop()
	defer scenePipeline.Stop()

	for {
		pixels := make([]byte, frameSize)

		_, err := io.ReadFull(output, pixels)
		if err != nil {
			if !errors.Is(err, io.EOF) &&
				!errors.Is(err, io.ErrUnexpectedEOF) {
				fmt.Println(
					"Raw frame read error:",
					err,
				)
			}
			return
		}

		frame := RawFrame{
			Width:  d.width,
			Height: d.height,
			Pixels: pixels,
		}
		d.session.updateLatestFrame(frame, time.Now().UTC())
		d.session.observeCloseView(frame, time.Now().UTC())

		count++

		if count%10 == 0 {
			fmt.Printf(
				"Decoded %d raw frames: %dx%d (%d bytes each)\n",
				count,
				frame.Width,
				frame.Height,
				len(frame.Pixels),
			)
		}

		// If Flutter requested OCR, analyze this frame.
		// The HTTP request runs in another goroutine.
		d.session.maybeRunOCR(frame)
		d.session.maybeScanSigns(frame)
		if d.session.ocrInProgress() {
			// Keep decoding live video, but do not compete with an explicit
			// accessibility request for CPU in the shared AI service.
			continue
		}

		// Normal YOLO frame selection remains unchanged.
		selected, metrics := selector.Select(frame)
		if !selected {
			continue
		}

		selectedCount++

		fmt.Printf(
			"Selected frame %d/%d | reason=%s | "+
				"sharpness=%.1f | brightness=%.1f | novelty=%.1f\n",
			selectedCount,
			count,
			metrics.Reason,
			metrics.Sharpness,
			metrics.Brightness,
			metrics.Novelty,
		)

		aiPipeline.Submit(frame)
		scenePipeline.Submit(frame)
	}
}

func (d *VideoDecoder) Close() {
	d.mu.Lock()

	if d.closed {
		d.mu.Unlock()
		return
	}

	d.closed = true
	_ = d.stdin.Close()
	d.mu.Unlock()

	d.cancel()

	<-d.done
	_ = d.cmd.Wait()
	<-decoderSlots

	fmt.Println("FFmpeg decoder stopped")
}
