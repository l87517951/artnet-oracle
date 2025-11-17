
ArtNet Oracle is a Clarity smart contract that helps detect and certify the originality of digital artworks. It records submissions (content hashes + metadata), enforces uniqueness, and allows a set of human/verifier principals to certify or reject submissions with evidence and confidence scores.

No cross‑contract calls. One contract. Simple, explicit data model.

## Highlights
- Register artists and track basic stats
- Submit artwork with a content hash (e.g., SHA‑256) and metadata hash
- Enforce uniqueness by content hash
- Certify, reject, or revoke with evidence and confidence score
- Public read‑only queries for status, content mapping, and stats
- Configurable minimum confidence threshold
- Event prints for key actions (submission, certification, rejection, revocation, challenge)

## Roles
- Owner: bootstraps verifiers, updates policy (min confidence), may revoke decisions
- Verifier: certify/reject pending submissions
- Artist: registers, then submits artwork

## Data Model (simplified)
- artists: principal → { registered-at, submitted, certified, rejected }
- artworks: id → { creator, title, content-hash, metadata-hash, submitted-at, status, decision-evidence?, decision-by?, decision-at?, confidence? }
- content-index: content-hash → id (enforces uniqueness)
- challenges: challenge-id → { art-id, challenger, reason, evidence, challenged-at }
- globals: owner? (optional principal), min-confidence (uint), counters (art-id, challenge-id)

Statuses (uint):
- 0 = PENDING, 1 = CERTIFIED, 2 = REJECTED, 3 = REVOKED

## Public Interface (selected)
- bootstrap-owner(new-owner)
- set-verifier(who, enabled)
- set-min-confidence(c)
- register-artist()
- submit-art(title, content-hash, metadata-hash)
- certify(id, confidence, evidence)
- reject(id, evidence)
- revoke(id, reason)
- challenge(id, reason, evidence)

Read‑only queries:
- get-art(id), get-status(id), get-artist-stats(p)
- get-content-id(content-hash)
- is-artist(p), is-verifier(p)
- get-min-confidence()

## Build and Validate
Prereqs: Clarinet installed.

Run checks from the project root:

```sh
clarinet check
```

## Notes
- One contract, no traits, no cross‑contract calls
- Fixed-size buffers for hashes: 32 bytes (e.g., SHA‑256)
- Bounded UTF‑8 strings for titles and challenge reasons
- No tokens or on-chain payments; this is a registry/oracle contract

## License
MIT