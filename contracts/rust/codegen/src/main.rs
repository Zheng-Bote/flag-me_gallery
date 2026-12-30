//! Erzeugt `contracts/rust/src/gen` aus `contracts/proto` (AD-34).
//!
//! Aufruf aus `contracts/rust`: `cargo run -p flagme-contracts-codegen`.

use std::path::Path;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
    let proto = root.join("proto");
    tonic_prost_build::configure()
        .out_dir(root.join("rust/src/gen"))
        .compile_protos(
            &[
                proto.join("flagme/common/v1/error.proto"),
                proto.join("flagme/common/v1/principal.proto"),
                proto.join("flagme/iam/v1/account.proto"),
                proto.join("flagme/iam/v1/audit.proto"),
                proto.join("flagme/iam/v1/auth.proto"),
                proto.join("flagme/webauthn/v1/webauthn.proto"),
            ],
            &[proto],
        )?;
    Ok(())
}
