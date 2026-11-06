package main

import (
	"encoding/binary"
	"fmt"
	"strings"

	"github.com/pion/rtp/codecs"
	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media/samplebuilder"
)

func vp8KeyframeSize(
	frame []byte,
) (uint16, uint16, bool) {
	if len(frame) < 10 ||
		frame[0]&1 != 0 {
		return 0, 0, false
	}

	if frame[3] != 0x9d ||
		frame[4] != 0x01 ||
		frame[5] != 0x2a {
		return 0, 0, false
	}

	width :=
		binary.LittleEndian.Uint16(frame[6:8]) & 0x3fff

	height :=
		binary.LittleEndian.Uint16(frame[8:10]) & 0x3fff

	if width == 0 ||
		height == 0 ||
		width > 1920 ||
		height > 1080 {
		return 0, 0, false
	}

	return width, height, true
}

func processVideoTrack(
	track *webrtc.TrackRemote,
	session *VisionSession,
) {
	if !strings.EqualFold(
		track.Codec().MimeType,
		webrtc.MimeTypeVP8,
	) {
		fmt.Println(
			"Unsupported video codec:",
			track.Codec().MimeType,
		)
		return
	}

	fmt.Println("Starting VP8 video processing")

	builder := samplebuilder.New(
		50,
		&codecs.VP8Packet{},
		track.Codec().ClockRate,
	)

	var decoder *VideoDecoder

	defer func() {
		if decoder != nil {
			decoder.Close()
		}
	}()

	var timestamp uint64
	frameCount := 0

	for {
		packet, _, err := track.ReadRTP()
		if err != nil {
			fmt.Println("Video track stopped:", err)
			return
		}

		builder.Push(packet)

		for {
			sample := builder.Pop()
			if sample == nil {
				break
			}

			if len(sample.Data) == 0 {
				continue
			}

			if decoder == nil {
				width, height, keyframe :=
					vp8KeyframeSize(sample.Data)

				if !keyframe {
					continue
				}

				decoder, err = startVideoDecoder(
					width,
					height,
					session,
				)
				if err != nil {
					fmt.Println(
						"Cannot start decoder:",
						err,
					)
					return
				}
			}

			frameCount++

			if err := decoder.WriteFrame(
				sample.Data,
				timestamp,
			); err != nil {
				fmt.Println(
					"Video decoding input failed:",
					err,
				)
				return
			}

			durationTicks := uint64(
				sample.Duration.Seconds() *
					float64(track.Codec().ClockRate),
			)

			if durationTicks == 0 {
				durationTicks = 1
			}

			timestamp += durationTicks

			if frameCount%60 == 0 {
				fmt.Printf(
					"Forwarded %d VP8 frames to FFmpeg\n",
					frameCount,
				)
			}
		}
	}
}
