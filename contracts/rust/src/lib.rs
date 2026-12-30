//! Einzige Quelle der aus den Verträgen erzeugten Rust-Typen (AD-34).

/// Mehrfach genutzte Messages.
pub mod common {
    pub mod v1 {
        include!("gen/flagme.common.v1.rs");
    }
}

/// Einrichten, Anmelden, Sessions, Konten und Audit-Ereignisse.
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

/// Erlaubte Aufrufer je Methode (AD-38).
pub mod access;

mod account;
mod permissions;
pub use account::AccountStatus;
pub use permissions::{Permission, Role};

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
    Forbidden,
    SetupLinkInvalid,
    SetupFailed,
    LoginFailed,
    ServiceUnavailable,
    UserNameTaken,
    GroupNameTaken,
    ChangeNotAllowed,
    TotpCodeInvalid,
    LoginTooOld,
    CsrfTokenInvalid,
    RateLimited,
}

impl ApiCode {
    pub const ALL: [Self; 19] = [
        Self::Ok,
        Self::ServiceDegraded,
        Self::NotFound,
        Self::MethodNotAllowed,
        Self::InternalError,
        Self::InvalidRequest,
        Self::Unauthenticated,
        Self::Forbidden,
        Self::SetupLinkInvalid,
        Self::SetupFailed,
        Self::LoginFailed,
        Self::ServiceUnavailable,
        Self::UserNameTaken,
        Self::GroupNameTaken,
        Self::ChangeNotAllowed,
        Self::TotpCodeInvalid,
        Self::LoginTooOld,
        Self::CsrfTokenInvalid,
        Self::RateLimited,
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
            Self::Forbidden => "FORBIDDEN",
            Self::SetupLinkInvalid => "SETUP_LINK_INVALID",
            Self::SetupFailed => "SETUP_FAILED",
            Self::LoginFailed => "LOGIN_FAILED",
            Self::ServiceUnavailable => "SERVICE_UNAVAILABLE",
            Self::UserNameTaken => "USER_NAME_TAKEN",
            Self::GroupNameTaken => "GROUP_NAME_TAKEN",
            Self::ChangeNotAllowed => "CHANGE_NOT_ALLOWED",
            Self::TotpCodeInvalid => "TOTP_CODE_INVALID",
            Self::LoginTooOld => "LOGIN_TOO_OLD",
            Self::CsrfTokenInvalid => "CSRF_TOKEN_INVALID",
            Self::RateLimited => "RATE_LIMITED",
        }
    }
}

impl common::v1::ErrorReason {
    /// Envelope-Code eines fachlichen Grundes (AD-11). Ohne Auffangzweig, damit ein
    /// neuer Grund ohne Zuordnung nicht übersetzt.
    #[must_use]
    pub const fn api_code(self) -> Option<ApiCode> {
        match self {
            Self::Unspecified => None,
            Self::SetupLinkInvalid => Some(ApiCode::SetupLinkInvalid),
            Self::SetupRejected => Some(ApiCode::SetupFailed),
            Self::LoginRejected => Some(ApiCode::LoginFailed),
            Self::SessionInvalid => Some(ApiCode::Unauthenticated),
            Self::PermissionMissing => Some(ApiCode::Forbidden),
            Self::InputInvalid => Some(ApiCode::InvalidRequest),
            Self::AccountNotFound => Some(ApiCode::NotFound),
            Self::UserNameTaken => Some(ApiCode::UserNameTaken),
            Self::GroupNameTaken => Some(ApiCode::GroupNameTaken),
            Self::ChangeNotAllowed => Some(ApiCode::ChangeNotAllowed),
            Self::TotpCodeInvalid => Some(ApiCode::TotpCodeInvalid),
            Self::LoginTooOld => Some(ApiCode::LoginTooOld),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::ApiCode;
    use super::access;
    use super::common::v1::ErrorReason;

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

    #[test]
    fn every_reason_has_an_api_code() {
        let proto = include_str!("../../proto/flagme/common/v1/error.proto");
        let names: Vec<&str> = proto
            .lines()
            .filter_map(|l| l.trim().strip_suffix(';')?.split_once(" = "))
            .map(|(name, _)| name)
            .filter(|name| name.starts_with("ERROR_REASON_"))
            .collect();
        assert_eq!(names.len(), 13);
        for name in names {
            let reason = ErrorReason::from_str_name(name).unwrap();
            assert_eq!(reason.as_str_name(), name);
            assert_eq!(
                reason.api_code().is_none(),
                reason == ErrorReason::Unspecified,
                "{name}"
            );
        }
    }

    /// Jede Methode der Protos hat genau einen Eintrag in ihrer `access.yaml` (AD-38).
    #[test]
    fn access_lists_cover_all_methods() {
        for (protos, access) in [
            (
                &[
                    include_str!("../../proto/flagme/iam/v1/auth.proto"),
                    include_str!("../../proto/flagme/iam/v1/audit.proto"),
                    include_str!("../../proto/flagme/iam/v1/account.proto"),
                ][..],
                access::IAM,
            ),
            (
                &[include_str!(
                    "../../proto/flagme/webauthn/v1/webauthn.proto"
                )],
                access::WEBAUTHN,
            ),
        ] {
            let mut expected: Vec<String> = Vec::new();
            for proto in protos {
                let word = |prefix: &str, end: char| -> Vec<String> {
                    proto
                        .lines()
                        .filter_map(|l| l.trim().strip_prefix(prefix)?.split(end).next())
                        .map(|w| w.trim().to_owned())
                        .collect()
                };
                // Je Datei genau ein Service, sonst ordnet der Test Methoden falsch zu.
                let (package, service) = (word("package ", ';'), word("service ", '{'));
                assert_eq!((package.len(), service.len()), (1, 1));
                let methods = word("rpc ", '(');
                expected.extend(
                    methods
                        .iter()
                        .map(|m| format!("{}.{}/{m}", package[0], service[0])),
                );
            }
            expected.push("grpc.health.v1.Health/Check".into());
            let listed: Vec<&str> = access.rules().map(|(method, _)| method).collect();
            assert_eq!(listed, expected);
        }
    }
}
