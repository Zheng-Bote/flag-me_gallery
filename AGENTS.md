<!-- bmad:context -->
<!-- Verified 2026-12-28 against 3124913. Managed by bmad-project-context; edits inside this block are replaced on refresh. Keep anything you want preserved outside the markers. -->

## FlagMe - The Geo Gallery

Selbst gehostete Bildverwaltung mit öffentlicher Galerie. Services in Rust, Web in Angular, PostgreSQL, H2O. Noch kein Code. Planung liegt in `_bmad-output/initiative-geogallery/`.

## Vorgaben

- Nie direkt auf `main` committen; Branch `<type>/<slug>` und Pull Request nutzen.
- Issues nur nach `.github/ISSUE_TEMPLATE/feature_spec.md` anlegen.
- Keine KI als Beitragende in Commits, Issues oder PRs nennen.
- Lizenzliste in `deny.toml` nie selbst erweitern; den Menschen fragen.
- Neue Sprache, neuer Service oder neue Aufrufkante: erst die Architektur ändern, dann bauen.

## Wo was liegt

- Vor jeder Codeänderung die im Ticket genannten ADs lesen: `_bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md`
- Tickets: `_bmad-output/initiative-geogallery/tickets/`
- Services, Bibliotheken und Web sind eigene Repos `flagme-<name>`; hier liegen nur Verträge, Deployment und Planung.

## Ausführen und prüfen

- TODO: Build- und Testbefehle (cargo, Angular) nach Story 1 eintragen.

## Abweichende Konventionen

- C++23 nur für den Exiv2-Hilfsprozess, Go nur für `backup-adapter` und Werkzeuge; sonst Rust.
- Intern gRPC/Protobuf; FlatBuffers nur zwischen api und Frontend.
- Bilddaten ändert nur `catalog`; andere Services rufen ihn per gRPC auf.
- Proto-Code nur aus der Crate `flagme-contracts` nutzen, nie im Service generieren.
<!-- /bmad:context -->
