---
id: 1
type: story
title: "Tracer: Browser erreicht über api und iam die Datenbank"
parent: epic-plattform-zugang
after: []
hitl: true
risk: high
---

# Tracer: Browser erreicht über api und iam die Datenbank

## Description

Legt die Repos und Ordner an (contracts/ mit der Rust-Crate flagme-contracts und deploy/ im Haupt-Repo flag-me_gallery; service-core, api und iam in Rust; libs/service-core, services/api, services/iam, web/ als eigene Repos flagme-service-core, flagme-api, flagme-iam, flagme-web). Alles läuft nativ auf macOS, ohne Container und ohne TLS (AD-54): Ein Kommando in `deploy/dev/` startet api, iam und die Angular-Shell (Spartan/UI), deren Dev-Server `/api` und `/health` an die api weiterleitet. PostgreSQL 18 liegt auf einem getrennten Server; `deploy/` legt dort Datenbank, Schema iam, Owner- und Laufzeitrolle an, die Migration läuft mit `sqlx migrate` als eigener Schritt mit der Owner-Rolle. Der DB-Zugang kommt aus der mit XChaCha20-Poly1305 verschlüsselten Datei von iam, der Schlüssel aus einer eigenen Datei mit Modus 0600. Die Shell liest `/health` als Envelope; die api fragt dafür per gRPC Health über UDS bei iam an, und iam meldet nur gesund, wenn seine DB-Verbindung mit der Laufzeitrolle steht. Beweist den Weg durch alle Schichten: gRPC über UDS in Rust, gemeinsame Verträge über getrennte Repos und die verschlüsselte Verbindung zur entfernten Datenbank.

Eine Person legt die GitHub-Repos an und stellt den Zugang zum PostgreSQL-Server bereit.

## Requirements

Verify: Im Browser zeigt http://localhost:<port>/ die Angular-Shell mit „api: gesund, iam: gesund, db: gesund“; `/health` antwortet im Envelope (AD-29). Ist iam beendet, zeigt die Shell „iam: nicht gesund“ und nach dem Neustart wieder „gesund“, ohne Neustart der api. Ist die Datenbank für iam nicht erreichbar, zeigt sie „db: nicht gesund“. Eine unverschlüsselte DB-Verbindung wird abgelehnt. Der Port der api ist von einem anderen Rechner aus nicht erreichbar. Die Konfigurationsdatei von iam enthält kein Passwort im Klartext. Ein Linux-Build von service-core enthält den macOS-Ersatz für Socket und Aufruferkennung nicht.

## References

- parent — _bmad-output/initiative-geogallery/tickets/epic-plattform-zugang/epic-plattform-zugang.md
- architecture — _bmad-output/initiative-geogallery/architecture-geogallery/architecture-geogallery.md, AD-3, AD-23, AD-26, AD-28, AD-29, AD-34, AD-36, AD-37, AD-54, Consistency Conventions, Stack, Structural Seed

## Notes

- Person legt die GitHub-Repos an und stellt auf dem PostgreSQL-Server (18.2) einen Zugang bereit, der Datenbank und Rollen anlegen darf; das Passwort geht nicht in Repo, Ticket oder Chat.
- H2O läuft auf dem Server von PostgreSQL und ist in dieser Story nicht beteiligt (AD-54).
- PostGIS und PGroonga fehlen auf dem Server und werden hier nicht gebraucht.
- Nicht hier: Socket Activation und getrennte Unix-User unter systemd, Container, H2O und TLS (Linux); `SO_PEERCRED`, Deadlines und Fehlerabbildung (AD-11), JSON-Logs und OTel liefert Story 4, CSP, TLS und Container Story 13, die Linux-Tests Story 3, die Wartungsseite Story 11.
- Die Services binden `contracts/` über einen ersten Git-Tag (AD-34).
