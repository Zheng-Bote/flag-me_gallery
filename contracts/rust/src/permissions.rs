//! Berechtigungen und Standardrollen (AD-10). Verbindlich sind die Dateien in
//! `contracts/permissions`; die Tests halten beide Seiten gleich.

/// Geschlossene Liste. Services verlangen eine Berechtigung, nie eine Rolle.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Permission {
    ImageUpload,
    ImageEdit,
    /// In den Papierkorb legen.
    ImageDelete,
    /// Endgültig löschen.
    ImagePurge,
    /// Sichtbarkeit fremder Inhalte ändern, nie bei privaten.
    ImageManage,
    AlbumEdit,
    AlbumPublish,
    UserRead,
    UserManage,
    SystemAdmin,
}

impl Permission {
    pub const ALL: [Self; 10] = [
        Self::ImageUpload,
        Self::ImageEdit,
        Self::ImageDelete,
        Self::ImagePurge,
        Self::ImageManage,
        Self::AlbumEdit,
        Self::AlbumPublish,
        Self::UserRead,
        Self::UserManage,
        Self::SystemAdmin,
    ];

    /// Name im `Principal`, im Audit-Log und in `permissions.yaml`.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::ImageUpload => "image.upload",
            Self::ImageEdit => "image.edit",
            Self::ImageDelete => "image.delete",
            Self::ImagePurge => "image.purge",
            Self::ImageManage => "image.manage",
            Self::AlbumEdit => "album.edit",
            Self::AlbumPublish => "album.publish",
            Self::UserRead => "user.read",
            Self::UserManage => "user.manage",
            Self::SystemAdmin => "system.admin",
        }
    }

    /// `None` für einen unbekannten Namen; er erlaubt nichts.
    #[must_use]
    pub fn from_name(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|p| p.as_str() == name)
    }
}

/// Standardrollen; ein Konto hat genau eine.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    Viewer,
    Editor,
    Admin,
}

impl Role {
    pub const ALL: [Self; 3] = [Self::Viewer, Self::Editor, Self::Admin];

    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Viewer => "viewer",
            Self::Editor => "editor",
            Self::Admin => "admin",
        }
    }

    /// `None` für eine unbekannte Rolle; sie erlaubt nichts.
    #[must_use]
    pub fn from_name(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|r| r.as_str() == name)
    }

    #[must_use]
    pub const fn permissions(self) -> &'static [Permission] {
        match self {
            Self::Viewer => &[],
            Self::Editor => &[
                Permission::ImageUpload,
                Permission::ImageEdit,
                Permission::ImageDelete,
                Permission::AlbumEdit,
            ],
            Self::Admin => &Permission::ALL,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Permission, Role};

    fn lines(yaml: &'static str) -> impl Iterator<Item = &'static str> {
        yaml.lines().filter(|l| !l.starts_with('#'))
    }

    /// Varianten, wie sie oben im Enum stehen: `ALL` allein bemerkte eine vergessene nicht.
    fn variants(name: &str) -> Vec<&'static str> {
        include_str!("permissions.rs")
            .lines()
            .skip_while(|l| *l != format!("pub enum {name} {{"))
            .skip(1)
            .take_while(|l| *l != "}")
            .map(str::trim)
            .filter(|l| !l.is_empty() && !l.starts_with("//") && !l.starts_with('#'))
            .map(|l| l.trim_end_matches(','))
            .collect()
    }

    #[test]
    fn all_lists_every_variant() {
        let permissions = Permission::ALL.map(|p| format!("{p:?}"));
        assert_eq!(variants("Permission"), permissions);
        let roles = Role::ALL.map(|r| format!("{r:?}"));
        assert_eq!(variants("Role"), roles);
    }

    #[test]
    fn permissions_match_their_file() {
        let listed: Vec<&str> = lines(include_str!("../../permissions/permissions.yaml"))
            .map(|l| l.strip_prefix("- ").unwrap())
            .collect();
        assert_eq!(listed, Permission::ALL.map(Permission::as_str));
    }

    #[test]
    fn roles_match_their_file() {
        let listed: Vec<(&str, Vec<&str>)> = lines(include_str!("../../permissions/roles.yaml"))
            .map(|l| {
                let (role, names) = l.split_once(": [").unwrap();
                let names = names.strip_suffix(']').unwrap();
                let names = names.split(", ").filter(|n| !n.is_empty()).collect();
                (role, names)
            })
            .collect();
        let known = Role::ALL.map(|r| {
            let names: Vec<&str> = r.permissions().iter().map(|p| p.as_str()).collect();
            (r.as_str(), names)
        });
        assert_eq!(listed, known);
    }

    #[test]
    fn openapi_knows_the_same_roles() {
        let roles = Role::ALL.map(Role::as_str).join(", ");
        let yaml = include_str!("../../openapi/api.yaml");
        assert!(yaml.contains(&format!(
            "role:\n          type: string\n          enum: [{roles}]"
        )));
    }

    #[test]
    fn unknown_names_are_nothing() {
        for permission in Permission::ALL {
            assert_eq!(Permission::from_name(permission.as_str()), Some(permission));
        }
        for role in Role::ALL {
            assert_eq!(Role::from_name(role.as_str()), Some(role));
        }
        for name in ["", "user", "user.", "USER.READ", "user.read ", "Admin"] {
            assert_eq!(Permission::from_name(name), None);
            assert_eq!(Role::from_name(name), None);
        }
    }
}
