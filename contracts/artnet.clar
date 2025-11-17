;; ArtNet Oracle - AI Art Originality Verification
;;
;; One-contract oracle that records artwork submissions (content hashes),
;; enforces uniqueness, and lets approved verifiers certify or reject
;; originality with confidence scores and evidence.
;;
;; - No cross-contract calls
;; - No traits
;; - Clean, explicit data model
;; - Public + read-only functions only as needed
;;
;; -----------------------------------------------------------------------------
;; Constants: statuses and error codes
;; -----------------------------------------------------------------------------

(define-constant STATUS-PENDING   u0)
(define-constant STATUS-CERTIFIED u1)
(define-constant STATUS-REJECTED  u2)
(define-constant STATUS-REVOKED   u3)

(define-constant ERR-NOT-OWNER         u100)
(define-constant ERR-NOT-VERIFIER      u101)
(define-constant ERR-NOT-ARTIST        u102)
(define-constant ERR-ALREADY-REGISTERED u103)
(define-constant ERR-DUPLICATE-CONTENT u104)
(define-constant ERR-UNKNOWN-ART       u105)
(define-constant ERR-BAD-STATUS        u106)
(define-constant ERR-LOW-CONFIDENCE    u107)
(define-constant ERR-OWNER-SET         u108)
(define-constant ERR-INVALID-INPUT     u109)

;; -----------------------------------------------------------------------------
;; Global variables and counters
;; -----------------------------------------------------------------------------

(define-data-var owner (optional principal) none)
(define-data-var min-confidence uint u70)      ;; required threshold for certification [0..100]
(define-data-var art-id-counter uint u0)       ;; auto-increment id for artworks
(define-data-var challenge-id-counter uint u0) ;; auto-increment id for challenges

;; -----------------------------------------------------------------------------
;; Core storage maps
;; -----------------------------------------------------------------------------

;; Registered artists and simple stats per principal
(define-map artists
  { who: principal }
  { registered-at: uint,
    submitted:     uint,
    certified:     uint,
    rejected:      uint })

;; Verifier registry managed by the owner
(define-map verifiers
  { who: principal }
  { enabled: bool,
    set-at:  uint })

;; Artwork records keyed by auto-increment id
(define-map artworks
  { id: uint }
  { creator:          principal,
    title:            (string-utf8 100),
    content-hash:     (buff 32),
    metadata-hash:    (buff 32),
    submitted-at:     uint,
    status:           uint,
    decision-evidence: (optional (buff 32)),
    decision-by:       (optional principal),
    decision-at:       (optional uint),
    confidence:        (optional uint),
    challenges:        uint })

;; Enforce uniqueness by content hash -> id
(define-map content-index
  { content-hash: (buff 32) }
  { id: uint })

;; Challenges against specific art decisions
(define-map challenges
  { id: uint }
  { art-id:      uint,
    challenger:  principal,
    reason:      (string-utf8 200),
    evidence:    (buff 32),
    challenged-at: uint })

;; -----------------------------------------------------------------------------
;; Read-only helpers
;; -----------------------------------------------------------------------------

(define-read-only (get-owner)
  (var-get owner))

(define-read-only (is-admin (p principal))
  (match (var-get owner)
    owner-p (is-eq p owner-p)
    false))

(define-read-only (is-verifier (p principal))
  (match (map-get? verifiers { who: p })
    v (get enabled v)
    false))

(define-read-only (is-artist (p principal))
  (is-some (map-get? artists { who: p })))

(define-read-only (get-min-confidence)
  (var-get min-confidence))

;; -----------------------------------------------------------------------------
;; Admin functions
;; -----------------------------------------------------------------------------

;; One-time bootstrap to set the owner.
(define-public (bootstrap-owner (new-owner principal))
  (begin
    (asserts! (is-none (var-get owner)) (err ERR-OWNER-SET))
    (var-set owner (some new-owner))
    (ok true)))

(define-public (set-verifier (who principal) (enabled bool))
  (begin
    (asserts! (is-admin tx-sender) (err ERR-NOT-OWNER))
    (map-set verifiers { who: who }
      { enabled: enabled, set-at: u0 })
    (ok enabled)))

(define-public (set-min-confidence (c uint))
  (begin
    (asserts! (is-admin tx-sender) (err ERR-NOT-OWNER))
    (asserts! (<= c u100) (err ERR-INVALID-INPUT))
    (var-set min-confidence c)
    (ok c)))

;; -----------------------------------------------------------------------------
;; Artist onboarding and submission
;; -----------------------------------------------------------------------------

(define-public (register-artist)
  (begin
    (asserts! (not (is-artist tx-sender)) (err ERR-ALREADY-REGISTERED))
    (map-set artists { who: tx-sender }
      { registered-at: u0,
        submitted:     u0,
        certified:     u0,
        rejected:      u0 })
    (ok true)))

(define-public (submit-art (title (string-utf8 100)) (content-hash (buff 32)) (metadata-hash (buff 32)))
  (let (
        (artist-opt (map-get? artists { who: tx-sender }))
       )
    (match artist-opt artist
      (begin
        (asserts! (> (len title) u0) (err ERR-INVALID-INPUT))
        (asserts! (is-none (map-get? content-index { content-hash: content-hash })) (err ERR-DUPLICATE-CONTENT))
        (let ((new-id (+ u1 (var-get art-id-counter))))
          (var-set art-id-counter new-id)
          (map-set artworks { id: new-id }
            { creator:           tx-sender,
              title:             title,
              content-hash:      content-hash,
              metadata-hash:     metadata-hash,
              submitted-at:      u0,
              status:            STATUS-PENDING,
              decision-evidence: none,
              decision-by:       none,
              decision-at:       none,
              confidence:        none,
              challenges:        u0 })
          (map-set content-index { content-hash: content-hash } { id: new-id })
          (map-set artists { who: tx-sender }
            { registered-at: (get registered-at artist),
              submitted:     (+ u1 (get submitted artist)),
              certified:     (get certified artist),
              rejected:      (get rejected artist) })
          (print { kind: "submitted", id: new-id, by: tx-sender })
          (ok new-id)))
      (err ERR-NOT-ARTIST))))

;; -----------------------------------------------------------------------------
;; Decision flows: certify, reject, revoke
;; -----------------------------------------------------------------------------

(define-public (certify (id uint) (confidence uint) (evidence (buff 32)))
  (let (
        (isv (is-verifier tx-sender))
        (art-opt (map-get? artworks { id: id }))
       )
    (begin
      (asserts! isv (err ERR-NOT-VERIFIER))
      (asserts! (<= confidence u100) (err ERR-INVALID-INPUT))
      (asserts! (>= confidence (var-get min-confidence)) (err ERR-LOW-CONFIDENCE))
      (match art-opt art
        (begin
          (asserts! (is-eq (get status art) STATUS-PENDING) (err ERR-BAD-STATUS))
          (map-set artworks { id: id }
            { creator:           (get creator art),
              title:             (get title art),
              content-hash:      (get content-hash art),
              metadata-hash:     (get metadata-hash art),
              submitted-at:      (get submitted-at art),
              status:            STATUS-CERTIFIED,
              decision-evidence: (some evidence),
              decision-by:       (some tx-sender),
              decision-at:       (some u0),
              confidence:        (some confidence),
              challenges:        (get challenges art) })
          (let ((creator (get creator art))
                (aopt (map-get? artists { who: (get creator art) })))
            (match aopt a
              (begin
                (map-set artists { who: creator }
                  { registered-at: (get registered-at a),
                    submitted:     (get submitted a),
                    certified:     (+ u1 (get certified a)),
                    rejected:      (get rejected a) })
                (print { kind: "certified", id: id, by: tx-sender, conf: confidence })
                (ok true))
              (err ERR-NOT-ARTIST))))
        (err ERR-UNKNOWN-ART)))))

(define-public (reject (id uint) (evidence (buff 32)))
  (let ((isv (is-verifier tx-sender))
        (art-opt (map-get? artworks { id: id })))
    (begin
      (asserts! isv (err ERR-NOT-VERIFIER))
      (match art-opt art
        (begin
          (asserts! (is-eq (get status art) STATUS-PENDING) (err ERR-BAD-STATUS))
          (map-set artworks { id: id }
            { creator:           (get creator art),
              title:             (get title art),
              content-hash:      (get content-hash art),
              metadata-hash:     (get metadata-hash art),
              submitted-at:      (get submitted-at art),
              status:            STATUS-REJECTED,
              decision-evidence: (some evidence),
              decision-by:       (some tx-sender),
              decision-at:       (some u0),
              confidence:        none,
              challenges:        (get challenges art) })
          (let ((creator (get creator art))
                (aopt (map-get? artists { who: (get creator art) })))
            (match aopt a
              (begin
                (map-set artists { who: creator }
                  { registered-at: (get registered-at a),
                    submitted:     (get submitted a),
                    certified:     (get certified a),
                    rejected:      (+ u1 (get rejected a)) })
                (print { kind: "rejected", id: id, by: tx-sender })
                (ok true))
              (err ERR-NOT-ARTIST))))
        (err ERR-UNKNOWN-ART)))))

(define-public (revoke (id uint) (reason (buff 32)))
  (let ((admin (is-admin tx-sender))
        (art-opt (map-get? artworks { id: id })))
    (begin
      (asserts! admin (err ERR-NOT-OWNER))
      (match art-opt art
        (begin
          (asserts! (is-eq (get status art) STATUS-CERTIFIED) (err ERR-BAD-STATUS))
          (map-set artworks { id: id }
            { creator:           (get creator art),
              title:             (get title art),
              content-hash:      (get content-hash art),
              metadata-hash:     (get metadata-hash art),
              submitted-at:      (get submitted-at art),
              status:            STATUS-REVOKED,
              decision-evidence: (some reason),
              decision-by:       (some tx-sender),
              decision-at:       (some u0),
              confidence:        none,
              challenges:        (get challenges art) })
          (print { kind: "revoked", id: id, by: tx-sender })
          (ok true))
        (err ERR-UNKNOWN-ART)))))

;; -----------------------------------------------------------------------------
;; Challenges
;; -----------------------------------------------------------------------------

(define-public (challenge (id uint) (reason (string-utf8 200)) (evidence (buff 32)))
  (let ((art-opt (map-get? artworks { id: id })))
    (match art-opt art
      (begin
        (asserts! (> (len reason) u0) (err ERR-INVALID-INPUT))
        (let ((cid (+ u1 (var-get challenge-id-counter))))
          (var-set challenge-id-counter cid)
          (map-set challenges { id: cid }
            { art-id: id,
              challenger: tx-sender,
              reason: reason,
              evidence: evidence,
              challenged-at: u0 })
          (map-set artworks { id: id }
            { creator:           (get creator art),
              title:             (get title art),
              content-hash:      (get content-hash art),
              metadata-hash:     (get metadata-hash art),
              submitted-at:      (get submitted-at art),
              status:            (get status art),
              decision-evidence: (get decision-evidence art),
              decision-by:       (get decision-by art),
              decision-at:       (get decision-at art),
              confidence:        (get confidence art),
              challenges:        (+ u1 (get challenges art)) })
          (print { kind: "challenge", id: id, challenge: cid, by: tx-sender })
          (ok cid)))
      (err ERR-UNKNOWN-ART))))

;; -----------------------------------------------------------------------------
;; Read-only queries
;; -----------------------------------------------------------------------------

(define-read-only (get-art (id uint))
  (map-get? artworks { id: id }))

(define-read-only (get-status (id uint))
  (match (map-get? artworks { id: id }) art
    (get status art)
    u404))

(define-read-only (get-artist-stats (p principal))
  (map-get? artists { who: p }))

(define-read-only (get-content-id (content-hash (buff 32)))
  (match (map-get? content-index { content-hash: content-hash }) ci
    (some (get id ci))
    none))

(define-read-only (count-ids)
  (tuple (art (var-get art-id-counter)) (challenge (var-get challenge-id-counter))))

;; Convenience mirrors
(define-read-only (is-registered (p principal)) (is-artist p))
(define-read-only (is-verifier? (p principal)) (is-verifier p))

;; -----------------------------------------------------------------------------
;; End of contract
;; -----------------------------------------------------------------------------
