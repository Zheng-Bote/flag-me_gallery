//! Einzige Quelle der aus den Verträgen erzeugten Rust-Typen (AD-34).

/// Mehrfach genutzte Messages.
pub mod common {
    pub mod v1 {
        include!("gen/flagme.common.v1.rs");
    }
}

/// Einrichten, Anmelden und Sessions.
pub mod iam {
    pub mod v1 {
        include!("gen/flagme.iam.v1.rs");
    }
}

/// Zustandslose Prüfung von Passkeys.
pub mod webauthn {
    pub mod v1 {
        include!("gen/flagme.webauthn.v1.rs");
    }
}

/// Namen der Einträge in gRPC Health (`grpc.health.v1`).
pub mod health {
    /// Gesamtzustand eines Service, einschließlich seiner Datenbank.
    pub const OVERALL: &str = "";
    /// Nur die Datenbankverbindung des Service.
    pub const DB: &str = "db";
}

/// Geschlossene Liste der Envelope-Codes aus `openapi/api.yaml` (AD-29).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApiCode {
    Ok,
    ServiceDegraded,
    NotFound,
    MethodNotAllowed,
    InternalError,
    InvalidRequest,
    Unauthenticated,
    SetupLinkInvalid,
    SetupFailed,
    LoginFailed,
    ServiceUnavailable,
}

impl ApiCode {
    pub const ALL: [Self; 11] = [
        Self::Ok,
        Self::ServiceDegraded,
        Self::NotFound,
        Self::MethodNotAllowed,
        Self::InternalError,
        Self::InvalidRequest,
        Self::Unauthenticated,
        Self::SetupLinkInvalid,
        Self::SetupFailed,
        Self::LoginFailed,
        Self::ServiceUnavailable,
    ];

    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "OK",
            Self::ServiceDegraded => "SERVICE_DEGRADED",
            Self::NotFound => "NOT_FOUND",
            Self::MethodNotAllowed => "METHOD_NOT_ALLOWED",
            Self::InternalError => "INTERNAL_ERROR",
            Self::InvalidRequest => "INVALID_REQUEST",
            Self::Unauthenticated => "UNAUTHENTICATED",
            Self::SetupLinkInvalid => "SETUP_LINK_INVALID",
            Self::SetupFailed => "SETUP_FAILED",
            Self::LoginFailed => "LOGIN_FAILED",
            Self::ServiceUnavailable => "SERVICE_UNAVAILABLE",
        }
    }
}

#[cfg(test)]
mod tests {
    use super::ApiCode;

    #[test]
    fn codes_match_openapi() {
        let yaml = include_str!("../../openapi/api.yaml");
        let listed: Vec<&str> = yaml
            .lines()
            .skip_while(|l| l.trim() != "Code:")
            .skip_while(|l| l.trim() != "enum:")
            .skip(1)
            .map_while(|l| l.trim().strip_prefix("- "))
            .collect();
        let known: Vec<&str> = ApiCode::ALL.iter().map(|c| c.as_str()).collect();
        assert_eq!(listed, known);
    }

    /// Jede Methode der Protos hat genau einen Eintrag in ihrer `access.yaml` (AD-38).
    #[test]
    fn access_lists_cover_all_methods() {
        for (proto, access) in [
            (
                include_str!("../../proto/flagme/iam/v1/auth.proto"),
                include_str!("../../proto/flagme/iam/v1/access.yaml"),
            ),
            (
                include_str!("../../proto/flagme/webauthn/v1/webauthn.proto"),
                include_str!("../../proto/flagme/webauthn/v1/access.yaml"),
            ),
        ] {
            let word = |prefix: &str, end: char| -> Vec<String> {
                proto
                    .lines()
                    .filter_map(|l| l.trim().strip_prefix(prefix)?.split(end).next())
                    .map(|w| w.trim().to_owned())
                    .collect()
            };
            let (package, service) = (word("package ", ';'), word("service ", '{'));
            let mut expected: Vec<String> = word("rpc ", '(')
                .iter()
                .map(|m| format!("{}.{}/{m}", package[0], service[0]))
                .collect();
            expected.push("grpc.health.v1.Health/Check".into());
            let listed: Vec<&str> = access
                .lines()
                .filter(|l| !l.starts_with('#'))
                .filter_map(|l| l.split(": ").next())
                .collect();
            assert_eq!(listed, expected);
        }
    }
}
