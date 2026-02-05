(define-non-fungible-token soulbound-identity uint)

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-token-owner (err u101))
(define-constant err-token-exists (err u102))
(define-constant err-token-not-found (err u103))
(define-constant err-transfer-not-allowed (err u104))
(define-constant err-invalid-metadata (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-already-verified (err u107))
(define-constant err-not-verified (err u108))
(define-constant err-cannot-endorse-self (err u109))
(define-constant err-endorsement-not-found (err u110))
(define-constant err-already-endorsed (err u111))
(define-constant err-attestation-not-found (err u112))
(define-constant err-attestation-exists (err u113))
(define-constant err-invalid-attester (err u114))
(define-constant err-metadata-frozen (err u115))
(define-constant err-token-expired (err u118))

(define-data-var token-id-nonce uint u1)
(define-data-var contract-uri (string-ascii 256) "")

(define-map token-metadata uint {
    name: (string-ascii 64),
    description: (string-ascii 256),
    image: (string-ascii 256),
    attributes: (string-ascii 512),
    verified: bool,
    frozen: bool,
    issued-at: uint,
    issuer: principal
})

(define-map identity-credentials principal {
    token-id: uint,
    verification-level: uint,
    credential-hash: (buff 32),
    metadata-uri: (string-ascii 256)
})

(define-map authorized-issuers principal bool)

(define-map verification-requests uint {
    requester: principal,
    token-id: uint,
    verification-data: (string-ascii 512),
    status: (string-ascii 16),
    requested-at: uint
})

(define-data-var verification-request-nonce uint u1)

(define-map endorsements { endorser: principal, endorsee: principal } {
    message: (string-ascii 256),
    strength: uint,
    endorsed-at: uint,
    endorser-verification-level: uint
})

(define-map endorsement-counts principal {
    given: uint,
    received: uint,
    reputation-score: uint
})

(define-data-var endorsement-weight-multiplier uint u10)

(define-map authorized-attesters principal bool)

(define-map attribute-attestations { subject: principal, attribute: (string-ascii 64), attester: principal } {
    value: (string-ascii 256),
    strength: uint,
    attested-at: uint,
    expires-at: uint
})

(define-read-only (get-owner (token-id uint))
    (ok (nft-get-owner? soulbound-identity token-id))
)

(define-read-only (get-last-token-id)
    (ok (- (var-get token-id-nonce) u1))
)

(define-read-only (get-token-uri (token-id uint))
    (match (map-get? token-metadata token-id)
        metadata (ok (some (get image metadata)))
        (ok none)
    )
)

(define-read-only (get-contract-uri)
    (ok (var-get contract-uri))
)

(define-read-only (get-token-metadata (token-id uint))
    (match (map-get? token-metadata token-id)
        metadata (ok (some metadata))
        (ok none)
    )
)

(define-read-only (get-identity-credentials (owner principal))
    (match (map-get? identity-credentials owner)
        credentials (ok (some credentials))
        (ok none)
    )
)

(define-read-only (is-token-verified (token-id uint))
    (match (map-get? token-metadata token-id)
        metadata 
        (let 
            (
                (verified (get verified metadata))
                (expiry (default-to u0 (map-get? identity-validity token-id)))
            )
            (ok (and verified (or (is-eq expiry u0) (< stacks-block-height expiry))))
        )
        (ok false)
    )
)

(define-read-only (is-authorized-issuer (issuer principal))
    (default-to false (map-get? authorized-issuers issuer))
)

(define-read-only (get-verification-request (request-id uint))
    (match (map-get? verification-requests request-id)
        request (ok (some request))
        (ok none)
    )
)

(define-read-only (verify-identity (owner principal) (expected-hash (buff 32)))
    (match (map-get? identity-credentials owner)
        credentials 
            (if (is-eq (get credential-hash credentials) expected-hash)
                (ok true)
                (ok false)
            )
        (ok false)
    )
)

(define-read-only (get-endorsement (endorser principal) (endorsee principal))
    (match (map-get? endorsements { endorser: endorser, endorsee: endorsee })
        endorsement (ok (some endorsement))
        (ok none)
    )
)

(define-read-only (get-endorsement-counts (user principal))
    (match (map-get? endorsement-counts user)
        counts (ok (some counts))
        (ok (some { given: u0, received: u0, reputation-score: u0 }))
    )
)

(define-read-only (calculate-reputation-score (user principal))
    (let
        (
            (user-credentials (map-get? identity-credentials user))
            (endorsement-data (default-to { given: u0, received: u0, reputation-score: u0 } (map-get? endorsement-counts user)))
        )
        (match user-credentials
            credentials
                (let
                    (
                        (base-score (* (get verification-level credentials) u20))
                        (endorsement-score (* (get received endorsement-data) (var-get endorsement-weight-multiplier)))
                        (verified-bonus (if (match (map-get? token-metadata (get token-id credentials)) metadata (get verified metadata) false) u50 u0))
                    )
                    (ok (+ base-score (+ endorsement-score verified-bonus)))
                )
            (ok u0)
        )
    )
)

(define-public (set-contract-uri (new-uri (string-ascii 256)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set contract-uri new-uri)
        (ok true)
    )
)

(define-public (add-authorized-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-issuers issuer true)
        (ok true)
    )
)

(define-public (remove-authorized-issuer (issuer principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-delete authorized-issuers issuer)
        (ok true)
    )
)

(define-public (mint-identity 
    (to principal)
    (name (string-ascii 64))
    (description (string-ascii 256))
    (image (string-ascii 256))
    (attributes (string-ascii 512))
    (credential-hash (buff 32))
    (metadata-uri (string-ascii 256))
)
    (let 
        (
            (token-id (var-get token-id-nonce))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        (asserts! (> (len name) u0) err-invalid-metadata)
        (asserts! (is-none (map-get? identity-credentials to)) err-token-exists)
        
        (try! (nft-mint? soulbound-identity token-id to))
        
        (map-set token-metadata token-id {
            name: name,
            description: description,
            image: image,
            attributes: attributes,
            verified: false,
            frozen: false,
            issued-at: stacks-block-height,
            issuer: tx-sender
        })
        
        (map-set identity-credentials to {
            token-id: token-id,
            verification-level: u0,
            credential-hash: credential-hash,
            metadata-uri: metadata-uri
        })
        
        (var-set token-id-nonce (+ token-id u1))
        (ok token-id)
    )
)

(define-public (verify-token (token-id uint))
    (let
        (
            (token-metadata-result (unwrap! (map-get? token-metadata token-id) err-token-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        (asserts! (not (get verified token-metadata-result)) err-already-verified)
        
        (map-set token-metadata token-id (merge token-metadata-result { verified: true }))
        (ok true)
    )
)

(define-public (update-verification-level (owner principal) (new-level uint))
    (let
        (
            (credentials (unwrap! (map-get? identity-credentials owner) err-token-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        
        (map-set identity-credentials owner (merge credentials { verification-level: new-level }))
        (ok true)
    )
)

(define-public (request-verification 
    (token-id uint)
    (verification-data (string-ascii 512))
)
    (let
        (
            (request-id (var-get verification-request-nonce))
            (token-owner (unwrap! (nft-get-owner? soulbound-identity token-id) err-token-not-found))
        )
        (asserts! (is-eq tx-sender token-owner) err-not-token-owner)
        
        (map-set verification-requests request-id {
            requester: tx-sender,
            token-id: token-id,
            verification-data: verification-data,
            status: "pending",
            requested-at: stacks-block-height
        })
        
        (var-set verification-request-nonce (+ request-id u1))
        (ok request-id)
    )
)

(define-public (process-verification-request 
    (request-id uint)
    (approved bool)
)
    (let
        (
            (request (unwrap! (map-get? verification-requests request-id) err-token-not-found))
            (token-id (get token-id request))
            (new-status (if approved "approved" "rejected"))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        
        (map-set verification-requests request-id (merge request { status: new-status }))
        
        (if approved
            (begin
                (try! (verify-token token-id))
                (ok approved)
            )
            (ok approved)
        )
    )
)

(define-public (update-metadata 
    (token-id uint)
    (new-image (string-ascii 256))
    (new-attributes (string-ascii 512))
)
    (let
        (
            (token-owner (unwrap! (nft-get-owner? soulbound-identity token-id) err-token-not-found))
            (current-metadata (unwrap! (map-get? token-metadata token-id) err-token-not-found))
        )
        (asserts! (is-eq tx-sender token-owner) err-not-token-owner)
        (asserts! (not (get frozen current-metadata)) err-metadata-frozen)
        
        (map-set token-metadata token-id (merge current-metadata {
            image: new-image,
            attributes: new-attributes
        }))
        
        (ok true)
    )
)

(define-public (freeze-metadata (token-id uint))
    (let
        (
            (token-owner (unwrap! (nft-get-owner? soulbound-identity token-id) err-token-not-found))
            (current-metadata (unwrap! (map-get? token-metadata token-id) err-token-not-found))
        )
        (asserts! (or (is-eq tx-sender token-owner) (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        (asserts! (not (get frozen current-metadata)) err-metadata-frozen)
        (map-set token-metadata token-id (merge current-metadata { frozen: true }))
        (ok true)
    )
)

(define-public (burn-identity (token-id uint))
    (let
        (
            (token-owner (unwrap! (nft-get-owner? soulbound-identity token-id) err-token-not-found))
        )
        (asserts! (is-eq tx-sender token-owner) err-not-token-owner)
        
        (try! (nft-burn? soulbound-identity token-id token-owner))
        (map-delete token-metadata token-id)
        (map-delete identity-credentials token-owner)
        
        (ok true)
    )
)

(define-public (transfer (token-id uint) (sender principal) (recipient principal))
    err-transfer-not-allowed
)

(define-read-only (get-identity-by-credential-hash (credential-hash (buff 32)))
    (fold check-credential-match 
        (list 
            u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20
            u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40
            u41 u42 u43 u44 u45 u46 u47 u48 u49 u50 u51 u52 u53 u54 u55 u56 u57 u58 u59 u60
            u61 u62 u63 u64 u65 u66 u67 u68 u69 u70 u71 u72 u73 u74 u75 u76 u77 u78 u79 u80
            u81 u82 u83 u84 u85 u86 u87 u88 u89 u90 u91 u92 u93 u94 u95 u96 u97 u98 u99 u100
        )
        { found: false, token-id: u0, owner: contract-owner, credential-hash: credential-hash }
    )
)

(define-private (check-credential-match 
    (token-id uint) 
    (state { found: bool, token-id: uint, owner: principal, credential-hash: (buff 32) })
)
    (if (get found state)
        state
        (match (nft-get-owner? soulbound-identity token-id)
            owner 
                (match (map-get? identity-credentials owner)
                    credentials
                        (if (is-eq (get credential-hash credentials) (get credential-hash state))
                            { found: true, token-id: token-id, owner: owner, credential-hash: (get credential-hash state) }
                            state
                        )
                    state
                )
            state
        )
    )
)

(define-read-only (get-tokens-by-verification-level (level uint))
    (fold check-verification-level
        (list 
            u1 u2 u3 u4 u5 u6 u7 u8 u9 u10 u11 u12 u13 u14 u15 u16 u17 u18 u19 u20
            u21 u22 u23 u24 u25 u26 u27 u28 u29 u30 u31 u32 u33 u34 u35 u36 u37 u38 u39 u40
            u41 u42 u43 u44 u45 u46 u47 u48 u49 u50 u51 u52 u53 u54 u55 u56 u57 u58 u59 u60
            u61 u62 u63 u64 u65 u66 u67 u68 u69 u70 u71 u72 u73 u74 u75 u76 u77 u78 u79 u80
            u81 u82 u83 u84 u85 u86 u87 u88 u89 u90 u91 u92 u93 u94 u95 u96 u97 u98 u99 u100
        )
        { tokens: (list), target-level: level }
    )
)

(define-private (check-verification-level 
    (token-id uint)
    (state { tokens: (list 100 uint), target-level: uint })
)
    (match (nft-get-owner? soulbound-identity token-id)
        owner
            (match (map-get? identity-credentials owner)
                credentials
                    (if (is-eq (get verification-level credentials) (get target-level state))
                        { tokens: (unwrap-panic (as-max-len? (append (get tokens state) token-id) u100)), target-level: (get target-level state) }
                        state
                    )
                state
            )
        state
    )
)

(define-public (batch-verify-tokens (token-ids (list 20 uint)))
    (begin
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        (ok (map verify-single-token token-ids))
    )
)

(define-private (verify-single-token (token-id uint))
    (match (map-get? token-metadata token-id)
        metadata
            (begin
                (map-set token-metadata token-id (merge metadata { verified: true }))
                true
            )
        false
    )
)

(define-read-only (get-contract-info)
    (ok {
        name: "Soulbound Identity NFT",
        total-supply: (- (var-get token-id-nonce) u1),
        contract-owner: contract-owner,
        contract-uri: (var-get contract-uri)
    })
)

(define-read-only (get-identity-summary (owner principal))
    (match (map-get? identity-credentials owner)
        credentials
            (match (map-get? token-metadata (get token-id credentials))
                metadata
                    (ok (some {
                        token-id: (get token-id credentials),
                        name: (get name metadata),
                        verified: (get verified metadata),
                        verification-level: (get verification-level credentials),
                        issued-at: (get issued-at metadata),
                        issuer: (get issuer metadata)
                    }))
                (ok none)
            )
        (ok none)
    )
)

(define-public (revoke-identity (token-id uint))
    (let
        (
            (token-owner (unwrap! (nft-get-owner? soulbound-identity token-id) err-token-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        
        (try! (nft-burn? soulbound-identity token-id token-owner))
        (map-delete token-metadata token-id)
        (map-delete identity-credentials token-owner)
        
        (ok true)
    )
)

(define-public (endorse-identity 
    (endorsee principal) 
    (message (string-ascii 256)) 
    (strength uint)
)
    (let
        (
            (endorser-credentials (unwrap! (map-get? identity-credentials tx-sender) err-token-not-found))
            (endorsee-credentials (unwrap! (map-get? identity-credentials endorsee) err-token-not-found))
            (endorsement-key { endorser: tx-sender, endorsee: endorsee })
            (current-endorser-counts (default-to { given: u0, received: u0, reputation-score: u0 } (map-get? endorsement-counts tx-sender)))
            (current-endorsee-counts (default-to { given: u0, received: u0, reputation-score: u0 } (map-get? endorsement-counts endorsee)))
        )
        (asserts! (not (is-eq tx-sender endorsee)) err-cannot-endorse-self)
        (asserts! (is-none (map-get? endorsements endorsement-key)) err-already-endorsed)
        (asserts! (<= strength u5) err-invalid-metadata)
        (asserts! (> strength u0) err-invalid-metadata)
        
        (map-set endorsements endorsement-key {
            message: message,
            strength: strength,
            endorsed-at: stacks-block-height,
            endorser-verification-level: (get verification-level endorser-credentials)
        })
        
        (map-set endorsement-counts tx-sender (merge current-endorser-counts { 
            given: (+ (get given current-endorser-counts) u1) 
        }))
        
        (map-set endorsement-counts endorsee (merge current-endorsee-counts { 
            received: (+ (get received current-endorsee-counts) u1),
            reputation-score: (+ (get reputation-score current-endorsee-counts) 
                (* strength (get verification-level endorser-credentials)))
        }))
        
        (ok true)
    )
)

(define-public (revoke-endorsement (endorsee principal))
    (let
        (
            (endorsement-key { endorser: tx-sender, endorsee: endorsee })
            (existing-endorsement (unwrap! (map-get? endorsements endorsement-key) err-endorsement-not-found))
            (current-endorser-counts (unwrap! (map-get? endorsement-counts tx-sender) err-token-not-found))
            (current-endorsee-counts (unwrap! (map-get? endorsement-counts endorsee) err-token-not-found))
        )
        (map-delete endorsements endorsement-key)
        
        (map-set endorsement-counts tx-sender (merge current-endorser-counts { 
            given: (if (> (get given current-endorser-counts) u0) 
                    (- (get given current-endorser-counts) u1) 
                    u0) 
        }))
        
        (map-set endorsement-counts endorsee (merge current-endorsee-counts { 
            received: (if (> (get received current-endorsee-counts) u0) 
                     (- (get received current-endorsee-counts) u1) 
                     u0),
            reputation-score: (if (>= (get reputation-score current-endorsee-counts) 
                                   (* (get strength existing-endorsement) (get endorser-verification-level existing-endorsement)))
                                (- (get reputation-score current-endorsee-counts) 
                                   (* (get strength existing-endorsement) (get endorser-verification-level existing-endorsement)))
                                u0)
        }))
        
        (ok true)
    )
)

(define-public (update-endorsement-weight (new-weight uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> new-weight u0) err-invalid-metadata)
        (var-set endorsement-weight-multiplier new-weight)
        (ok true)
    )
)

(define-read-only (has-endorsement (endorser principal) (endorsee principal))
    (is-some (map-get? endorsements { endorser: endorser, endorsee: endorsee }))
)

(define-read-only (get-total-endorsements-received (user principal))
    (let
        (
            (counts (map-get? endorsement-counts user))
        )
        (match counts
            data (get received data)
            u0
        )
    )
)

(define-read-only (get-total-endorsements-given (user principal))
    (let
        (
            (counts (map-get? endorsement-counts user))
        )
        (match counts
            data (get given data)
            u0
        )
    )
)

(define-read-only (is-authorized-attester (attester principal))
    (default-to false (map-get? authorized-attesters attester))
)

(define-read-only (get-attribute-attestation (subject principal) (attribute (string-ascii 64)) (attester principal))
    (match (map-get? attribute-attestations { subject: subject, attribute: attribute, attester: attester })
        attestation (ok (some attestation))
        (ok none)
    )
)

(define-read-only (has-valid-attribute (subject principal) (attribute (string-ascii 64)) (attester principal))
    (match (map-get? attribute-attestations { subject: subject, attribute: attribute, attester: attester })
        attestation
            (if (< stacks-block-height (get expires-at attestation))
                true
                false
            )
        false
    )
)

(define-public (add-authorized-attester (attester principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-attesters attester true)
        (ok true)
    )
)

(define-public (remove-authorized-attester (attester principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-delete authorized-attesters attester)
        (ok true)
    )
)

(define-public (attest-attribute
    (subject principal)
    (attribute (string-ascii 64))
    (value (string-ascii 256))
    (strength uint)
    (duration uint)
)
    (let
        (
            (attestation-key { subject: subject, attribute: attribute, attester: tx-sender })
            (expiration (+ stacks-block-height duration))
        )
        (asserts! (is-authorized-attester tx-sender) err-invalid-attester)
        (asserts! (is-none (map-get? identity-credentials subject)) err-token-not-found)
        (asserts! (is-none (map-get? attribute-attestations attestation-key)) err-attestation-exists)
        (asserts! (> strength u0) err-invalid-metadata)
        (asserts! (<= strength u5) err-invalid-metadata)
        (asserts! (> duration u0) err-invalid-metadata)

        (map-set attribute-attestations attestation-key {
            value: value,
            strength: strength,
            attested-at: stacks-block-height,
            expires-at: expiration
        })

        (ok true)
    )
)

(define-public (revoke-attribute-attestation
    (subject principal)
    (attribute (string-ascii 64))
)
    (let
        (
            (attestation-key { subject: subject, attribute: attribute, attester: tx-sender })
        )
        (asserts! (is-some (map-get? attribute-attestations attestation-key)) err-attestation-not-found)

        (map-delete attribute-attestations attestation-key)
        (ok true)
    )
)

(map-set authorized-issuers contract-owner true)
(map-set authorized-attesters contract-owner true)

(define-constant err-alias-unavailable (err u116))
(define-constant err-alias-length-invalid (err u117))

(define-map aliases (string-ascii 48) principal)
(define-map owner-aliases principal (string-ascii 48))
(define-map identity-validity uint uint)

(define-read-only (get-alias-by-owner (owner principal))
    (ok (map-get? owner-aliases owner))
)

(define-read-only (get-owner-by-alias (alias (string-ascii 48)))
    (ok (map-get? aliases alias))
)

(define-public (register-alias (alias (string-ascii 48)))
    (let
        (
            (current-owner-alias (map-get? owner-aliases tx-sender))
        )
        (asserts! (is-some (map-get? identity-credentials tx-sender)) err-token-not-found)
        (asserts! (>= (len alias) u3) err-alias-length-invalid)
        (asserts! (is-none (map-get? aliases alias)) err-alias-unavailable)

        (match current-owner-alias
            old-alias (map-delete aliases old-alias)
            true
        )

        (map-set aliases alias tx-sender)
        (map-set owner-aliases tx-sender alias)
        (ok true)
    )
)

(define-public (set-identity-validity (token-id uint) (duration uint))
    (let
        (
            (token-owner (unwrap! (nft-get-owner? soulbound-identity token-id) err-token-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized-issuer tx-sender)) err-unauthorized)
        (map-set identity-validity token-id (+ stacks-block-height duration))
        (ok true)
    )
)

(define-read-only (get-identity-validity (token-id uint))
    (ok (default-to u0 (map-get? identity-validity token-id)))
)
