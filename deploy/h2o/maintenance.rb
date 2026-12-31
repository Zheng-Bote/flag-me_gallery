# Wartungsseite, solange die api nicht erreichbar ist (R25).
#
# H2O meldet jeden Verbindungsfehler zur api als 502; die api selbst antwortet nie
# damit. error-doc genügt nicht: PATCH und DELETE bekämen "method not allowed".
page = File.read("/etc/h2o/flagme/maintenance.html")

# H2O.next liest den Inhalt der Anfrage ganz in den Speicher, und H2O erlaubt 1 GB.
# Die api nimmt höchstens 64 KiB an; hier ist nur die Grenze zum Schutz des Servers.
max_body = 1024 * 1024

lambda do |env|
  next [413, {"content-type" => "text/plain"}, ["request entity too large\n"]] if env["CONTENT_LENGTH"].to_i > max_body

  status, headers, body = H2O.next.call(env)
  next [status, headers, body] unless status == 502

  [503, {
    "content-type" => "text/html; charset=utf-8",
    "cache-control" => "no-store",
    "retry-after" => "60",
    "content-security-policy" => "default-src 'none'; style-src 'sha256-nNnB84RoMYHKr3P0cFGjAZPOdTFRZ/gKdCqbKbPx59Q='; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
  }, [page]]
end
