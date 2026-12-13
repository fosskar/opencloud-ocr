package main

import (
	"log/slog"
	"os"

	"github.com/fosskar/opencloud-ocr/internal/ocr"
)

func main() {
	if err := ocr.Run(os.Args[1:]); err != nil {
		slog.Error("exiting", "error", err)
		os.Exit(1)
	}
}
