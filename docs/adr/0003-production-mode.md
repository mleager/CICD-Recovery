# ADR-0003: Run the image in production mode

**Status:** Accepted (2026-12-11). Resolves master context §21.11 for Project 2.

## Context

The Ecom-Base image has two modes:
- **`local`:** loopback only, TLS optional.
- **`production`:** an HTTPS origin, a TLS certificate and key, `sslmode=verify-full` to PostgreSQL, `MAIL_MODE=smtp`, `Secure` cookies and HSTS. The checks are enforced at startup.

## Decision

The lab runs every release in `production` mode, as the Ecom-Base Compose deployment profile does: the API terminates TLS itself, PostgreSQL requires TLS, and Mailpit captures mail over STARTTLS.

## Alternatives

- **`local` mode.** Fewer certificates, but the lab would no longer be a production-like deployment. It would also hide a realistic class of release failures: wrong CA, missing certificate, origin mismatch.

## Rationale

- The startup checks are part of what a safe rollout has to satisfy.
- A configuration fault, such as a wrong CA, becomes a realistic way to stage the failing-health scenario without touching code.

## Consequences

- The lab needs certificates for the API, PostgreSQL and Mailpit ([ADR-0009](0009-cert-manager-lab-ca.md)).
- Probes must use HTTPS.
- The browser origin is fixed at `https://localhost:8443`.

## Risks

- Certificate setup is the most likely cause of a failing `lab-up`. Mitigation: `lab-up` waits for each certificate to be `Ready` and prints the failing one.
