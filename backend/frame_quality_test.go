package main

import (
	"math/rand"
	"strings"
	"testing"
)

// texturedFrame: a 640x480 scene with edges at several scales.
func texturedFrame(brightness float64) RawFrame {
	const width, height = 640, 480
	random := rand.New(rand.NewSource(3))
	pixels := make([]byte, width*height*3)
	blocks := make([]float64, (width/8)*(height/8))
	for i := range blocks {
		blocks[i] = random.Float64()
	}
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			value := 70 + 40*blocks[(y/8)*(width/8)+x/8]
			if (x/80+y/80)%2 == 0 {
				value += 110
			}
			value *= brightness
			for c := 0; c < 3; c++ {
				pixels[(y*width+x)*3+c] = byte(value)
			}
		}
	}
	return RawFrame{Width: width, Height: height, Pixels: pixels}
}

// boxBlur: an out-of-focus frame (horizontal, then vertical average).
func boxBlur(frame RawFrame, length int) RawFrame {
	return transpose(lineBlur(transpose(lineBlur(frame, length)), length))
}

func transpose(frame RawFrame) RawFrame {
	out := RawFrame{Width: frame.Height, Height: frame.Width, Pixels: make([]byte, len(frame.Pixels))}
	for y := 0; y < frame.Height; y++ {
		for x := 0; x < frame.Width; x++ {
			copy(out.Pixels[(x*out.Width+y)*3:(x*out.Width+y)*3+3], frame.Pixels[(y*frame.Width+x)*3:(y*frame.Width+x)*3+3])
		}
	}
	return out
}

// lineBlur averages each pixel with its horizontal neighbours.
func lineBlur(frame RawFrame, length int) RawFrame {
	out := RawFrame{Width: frame.Width, Height: frame.Height, Pixels: make([]byte, len(frame.Pixels))}
	for y := 0; y < frame.Height; y++ {
		for x := 0; x < frame.Width; x++ {
			for c := 0; c < 3; c++ {
				sum, count := 0, 0
				for dx := -length / 2; dx <= length/2; dx++ {
					if xx := x + dx; xx >= 0 && xx < frame.Width {
						sum += int(frame.Pixels[(y*frame.Width+xx)*3+c])
						count++
					}
				}
				out.Pixels[(y*frame.Width+x)*3+c] = byte(sum / count)
			}
		}
	}
	return out
}

func TestFrameQualityTellsDarkFromShaky(t *testing.T) {
	sharp, ok := measureFrameQuality(texturedFrame(1))
	if !ok || sharp.dim() || sharp.shaky() {
		t.Fatalf("a sharp lit frame is fine: %+v", sharp)
	}
	shaky, _ := measureFrameQuality(boxBlur(texturedFrame(1), 25))
	if !shaky.shaky() {
		t.Fatalf("a strongly blurred frame is shaky: %+v", shaky)
	}
	dark, _ := measureFrameQuality(texturedFrame(0.12))
	if !dark.tooDark() || dark.shaky() {
		t.Fatalf("a very dark frame is too dark, not shaky: %+v", dark)
	}
	dim, _ := measureFrameQuality(texturedFrame(0.3))
	if dim.tooDark() || !dim.dim() {
		t.Fatalf("a dim frame is answered with a note: %+v", dim)
	}
	plain := RawFrame{Width: 640, Height: 480, Pixels: make([]byte, 640*480*3)}
	for i := range plain.Pixels {
		plain.Pixels[i] = 150
	}
	if flat, _ := measureFrameQuality(plain); flat.shaky() {
		t.Fatalf("a plain wall has no edges but is not shaky: %+v", flat)
	}
	if _, ok := measureFrameQuality(RawFrame{Width: 64, Height: 48, Pixels: make([]byte, 64*48*3)}); ok {
		t.Fatal("tiny frames are not judged")
	}
}

func TestBadFrameAnswersAreSpoken(t *testing.T) {
	if !strings.Contains(tooDarkAnswer(false), "too dark") || !strings.Contains(tooDarkAnswer(true), "العتمة") {
		t.Fatal("too dark")
	}
	if !strings.Contains(holdStillAnswer(false), "Hold the phone still") || !strings.Contains(holdStillAnswer(true), "ثبّت") {
		t.Fatal("hold still")
	}
	if got := withDimNote("I see a chair.", false); !strings.HasPrefix(got, "It's dim") || !strings.HasSuffix(got, "a chair.") {
		t.Fatalf("dim %q", got)
	}
}
