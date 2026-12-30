//! Zustand eines Kontos.

/// Geschlossene Liste. Anmelden kann sich nur ein aktives Konto; deaktiviert und
/// gesperrt wirken gleich.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AccountStatus {
    Active,
    Disabled,
    Locked,
}

impl AccountStatus {
    pub const ALL: [Self; 3] = [Self::Active, Self::Disabled, Self::Locked];

    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Active => "active",
            Self::Disabled => "disabled",
            Self::Locked => "locked",
        }
    }

    #[must_use]
    pub fn from_name(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|s| s.as_str() == name)
    }
}

#[cfg(test)]
mod tests {
    use super::AccountStatus;

    #[test]
    fn openapi_knows_the_same_values() {
        let names = AccountStatus::ALL.map(AccountStatus::as_str).join(", ");
        let yaml = include_str!("../../openapi/api.yaml");
        assert!(yaml.contains(&format!(
            "AccountStatus:\n      type: string\n      enum: [{names}]"
        )));
        for status in AccountStatus::ALL {
            assert_eq!(AccountStatus::from_name(status.as_str()), Some(status));
        }
        for name in ["", "Active", "gone"] {
            assert_eq!(AccountStatus::from_name(name), None);
        }
    }
}
