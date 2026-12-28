//! Einzige Quelle der aus den Verträgen erzeugten Rust-Typen (AD-34).

/// Mehrfach genutzte Messages.
pub mod common {
    pub mod v1 {
        include!("gen/flagme.common.v1.rs");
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
}

impl ApiCode {
    pub const ALL: [Self; 5] = [
        Self::Ok,
        Self::ServiceDegraded,
        Self::NotFound,
        Self::MethodNotAllowed,
        Self::InternalError,
    ];

    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "OK",
            Self::ServiceDegraded => "SERVICE_DEGRADED",
            Self::NotFound => "NOT_FOUND",
            Self::MethodNotAllowed => "METHOD_NOT_ALLOWED",
            Self::InternalError => "INTERNAL_ERROR",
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
}
