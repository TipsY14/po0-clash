//go:build android && cgo

package main

import "C"

//export onNetworkChanged
func onNetworkChanged() {
	safeGoDetached("onNetworkChanged", handleNetworkChanged)
}

//export setUiVisible
func setUiVisible(visible bool) {
	handleSetUiVisible(visible)
}
