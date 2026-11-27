// bitcoin-core/secp256k1 (MIT, ThirdParty/secp256k1 at v0.8.0) for the ECDH of PlayStation Remote Play: no Apple API has
// the secp256k1 curve. Only the library core and the ECDH module are built (Package.swift).
#include "../secp256k1/include/secp256k1.h"
#include "../secp256k1/include/secp256k1_ecdh.h"
