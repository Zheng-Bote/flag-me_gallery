/// Inhalt einer `access.yaml`: je Zeile `<paket>.<service>/<methode>: [<aufrufer>, …]`.
#[derive(Debug, Clone, Copy)]
pub struct AccessList(&'static str);

pub const IAM: AccessList = AccessList(include_str!("../../proto/flagme/iam/v1/access.yaml"));
pub const WEBAUTHN: AccessList =
    AccessList(include_str!("../../proto/flagme/webauthn/v1/access.yaml"));

impl AccessList {
    /// Methoden mit ihren Aufrufern. Eine unlesbare Zeile fehlt und erlaubt damit nichts.
    pub fn rules(self) -> impl Iterator<Item = (&'static str, Vec<&'static str>)> {
        self.0.lines().filter_map(rule)
    }
}

fn rule(line: &'static str) -> Option<(&'static str, Vec<&'static str>)> {
    if line.starts_with('#') {
        return None;
    }
    let (method, callers) = line.split_once(": ")?;
    let callers = callers.strip_prefix('[')?.strip_suffix(']')?;
    Some((method, callers.split(',').map(str::trim).collect()))
}

#[cfg(test)]
mod tests {
    use super::{IAM, WEBAUTHN, rule};

    #[test]
    fn every_line_is_readable_and_names_known_services() {
        for list in [IAM, WEBAUTHN] {
            let lines = list.0.lines().filter(|l| !l.starts_with('#')).count();
            assert_eq!(list.rules().count(), lines);
            for (method, callers) in list.rules() {
                assert!(!callers.is_empty(), "{method}");
                for caller in callers {
                    assert!(["api", "iam"].contains(&caller), "{method}: {caller}");
                }
            }
        }
    }

    #[test]
    fn unreadable_lines_allow_nothing() {
        for line in ["", "# a: [api]", "a", "a: api", "a: [api", "a:[api]"] {
            assert_eq!(rule(line), None, "{line}");
        }
        assert_eq!(rule("a: [api, iam]"), Some(("a", vec!["api", "iam"])));
    }
}
