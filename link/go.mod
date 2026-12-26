module github.com/neoquest/neoquest.nvim/link

go 1.26

// Exact toolchain: security fixes in net/http and crypto, and byte-identical release builds.
toolchain go1.26.12

require github.com/coder/websocket v1.8.17
