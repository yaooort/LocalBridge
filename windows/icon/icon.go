// Package icon builds the small status icons shown in the notification area.
package icon

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"io"
)

// WithDot returns a 32-bit .ico of a PNG with a status dot in its lower right corner.
func WithDot(source io.Reader, dot color.NRGBA) ([]byte, error) {
	decoded, err := png.Decode(source)
	if err != nil {
		return nil, err
	}
	size := decoded.Bounds().Dx()
	picture := image.NewNRGBA(image.Rect(0, 0, size, size))
	draw.Draw(picture, picture.Bounds(), decoded, decoded.Bounds().Min, draw.Src)
	radius := float64(size) * 0.2
	center := float64(size) - radius - 1.5
	for y := range size {
		for x := range size {
			dx, dy := float64(x)+0.5-center, float64(y)+0.5-center
			switch distance := dx*dx + dy*dy; {
			case distance <= radius*radius:
				picture.SetNRGBA(x, y, dot)
			case distance <= (radius+1.5)*(radius+1.5):
				picture.SetNRGBA(x, y, color.NRGBA{255, 255, 255, 255})
			}
		}
	}

	// ICO holds a bottom-up BGRA bitmap followed by a 1-bit mask, unused with alpha.
	maskSize := (size + 31) / 32 * 4 * size
	pixelSize := size * size * 4
	var output bytes.Buffer
	write := func(values ...any) {
		for _, value := range values {
			binary.Write(&output, binary.LittleEndian, value)
		}
	}
	write(uint16(0), uint16(1), uint16(1))
	write(uint8(size), uint8(size), uint8(0), uint8(0), uint16(1), uint16(32), uint32(40+pixelSize+maskSize), uint32(22))
	write(uint32(40), int32(size), int32(size*2), uint16(1), uint16(32), uint32(0), uint32(pixelSize+maskSize), int32(0), int32(0), uint32(0), uint32(0))
	for y := size - 1; y >= 0; y-- {
		for x := range size {
			pixel := picture.NRGBAAt(x, y)
			output.Write([]byte{pixel.B, pixel.G, pixel.R, pixel.A})
		}
	}
	output.Write(make([]byte, maskSize))
	return output.Bytes(), nil
}
