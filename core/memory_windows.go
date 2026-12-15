//go:build windows

package main

import "syscall"

var (
	kernel32DLL              = syscall.NewLazyDLL("kernel32.dll")
	procGetCurrentProcess    = kernel32DLL.NewProc("GetCurrentProcess")
	procSetProcessWorkingSet = kernel32DLL.NewProc("SetProcessWorkingSetSize")
)

func releaseCleanMappings() {
	handle, _, _ := procGetCurrentProcess.Call()
	if handle == 0 {
		return
	}
	trim := ^uintptr(0)
	_, _, _ = procSetProcessWorkingSet.Call(handle, trim, trim)
}
