#pragma once
#include <string>

#include "davinci/net/quic/quic_stack.hpp"

// What this iPad brings to the core's QUIC stack: its key, kept as PEM text in the Keychain, and the queue limits.
namespace dvb {

// A new P-256 private key as PEM; empty when it cannot be made.
std::string make_key();
// The SHA-256 of the key's public half as lowercase hex, the name peers know it by; empty when the text holds no key.
std::string key_hash(const std::string& pem);
// Writes the key into dir with a self-signed certificate that carries it, as the files the stack loads; false when it cannot.
bool write_identity(const std::string& pem, const std::string& dir, dv::net::QuicIdentity& into);

// The main node's own limits, copied from its main.cpp until the core keeps the one set both sides use.
dv::net::QueueLimits queue_limits();

} // namespace dvb
