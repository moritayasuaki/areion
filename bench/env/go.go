// Direct calls to the C ABI through cgo.
package main

/*
#include "areion.h"
#include "areion_many.h"
*/
import "C"

import (
	"fmt"
	"os"
	"strconv"
	"time"
	"unsafe"
)

func usage() {
	fmt.Fprintln(os.Stderr, "Expected 256|512|256-inverse|512-inverse BATCH(1..4096) ROUNDS(1..10000000)")
	os.Exit(2)
}

func count(s string, max uint64) int {
	n, err := strconv.ParseUint(s, 10, 32)
	if err != nil || n == 0 || n > max {
		usage()
	}
	return int(n)
}

func main() {
	if len(os.Args) != 4 {
		usage()
	}
	op := os.Args[1]
	var width int
	switch op {
	case "256", "256-inverse":
		width = 32
	case "512", "512-inverse":
		width = 64
	default:
		usage()
	}
	batch := count(os.Args[2], 4096)
	rounds := count(os.Args[3], 10000000)
	size := batch * width
	storage := make([]byte, size+63)
	offset := int(-uintptr(unsafe.Pointer(&storage[0])) & 63)
	buf := storage[offset : offset+size]
	for j := range buf {
		buf[j] = byte(j*29 + 7 + j/256)
	}

	// Each call uses the same pointer-free byte slice and retains no pointer.
	p := (*C.uint8_t)(unsafe.Pointer(&buf[0]))
	n := C.size_t(batch)
	var start time.Time
	switch {
	case op == "256" && batch == 1:
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion256(p, p)
		}
	case op == "512" && batch == 1:
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion512(p, p)
		}
	case op == "256-inverse" && batch == 1:
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion256_inverse(p, p)
		}
	case op == "512-inverse" && batch == 1:
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion512_inverse(p, p)
		}
	case op == "256":
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion256_many(p, p, n)
		}
	case op == "512":
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion512_many(p, p, n)
		}
	case op == "256-inverse":
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion256_inverse_many(p, p, n)
		}
	case op == "512-inverse":
		start = time.Now()
		for i := 0; i < rounds; i++ {
			C.areion512_inverse_many(p, p, n)
		}
	}
	ns := time.Since(start).Nanoseconds()
	fmt.Printf("%d %d %x\n", uint64(batch)*uint64(rounds), ns, buf)
}
