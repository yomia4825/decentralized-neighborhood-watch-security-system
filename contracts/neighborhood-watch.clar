;; Decentralized Neighborhood Watch Security System
;; A blockchain-based security system for community incident reporting,
;; verification, and reputation management

;; ===========================================
;; CONSTANTS
;; ===========================================

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-WATCH-NOT-FOUND (err u101))
(define-constant ERR-INCIDENT-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-VERIFIED (err u103))
(define-constant ERR-INVALID-INPUT (err u104))
(define-constant ERR-INSUFFICIENT-REPUTATION (err u105))
(define-constant ERR-WATCH-ALREADY-EXISTS (err u106))

;; Reputation thresholds
(define-constant MIN-REPUTATION-TO-VERIFY u10)
(define-constant REPUTATION-REWARD-REPORT u5)
(define-constant REPUTATION-REWARD-VERIFY u3)
(define-constant REPUTATION-PENALTY-FALSE-REPORT u10)

;; Maximum values
(define-constant MAX-DESCRIPTION-LENGTH u500)
(define-constant MAX-WATCH-NAME-LENGTH u100)

;; ===========================================
;; DATA VARIABLES
;; ===========================================

;; Global counters
(define-data-var watch-id-counter uint u0)
(define-data-var incident-id-counter uint u0)

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; ===========================================
;; DATA MAPS
;; ===========================================

;; Neighborhood watches data
(define-map neighborhood-watches
    uint ;; watch-id
    {
        name: (string-ascii 100),
        creator: principal,
        area-radius: uint,
        created-at: uint,
        active: bool,
        member-count: uint
    }
)

;; Watch members
(define-map watch-members
    { watch-id: uint, member: principal }
    {
        joined-at: uint,
        is-admin: bool,
        reputation-in-watch: uint
    }
)

;; Incident reports
(define-map incidents
    uint ;; incident-id
    {
        watch-id: uint,
        reporter: principal,
        description: (string-ascii 500),
        incident-type: (string-ascii 50),
        reported-at: uint,
        verification-count: uint,
        verified: bool,
        severity: uint
    }
)

;; Incident verifications
(define-map incident-verifications
    { incident-id: uint, verifier: principal }
    {
        verified-at: uint,
        is-valid: bool,
        comment: (string-ascii 200)
    }
)

;; Member global reputation
(define-map member-reputation
    principal
    {
        total-reports: uint,
        verified-reports: uint,
        total-verifications: uint,
        reputation-score: uint,
        last-activity: uint
    }
)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

;; Increment watch ID counter
(define-private (increment-watch-id)
    (let ((current-id (var-get watch-id-counter)))
        (var-set watch-id-counter (+ current-id u1))
        current-id
    )
)

;; Increment incident ID counter
(define-private (increment-incident-id)
    (let ((current-id (var-get incident-id-counter)))
        (var-set incident-id-counter (+ current-id u1))
        current-id
    )
)

;; Update member reputation
(define-private (update-member-reputation (member principal) (score-change int))
    (let (
        (current-rep (default-to 
            { total-reports: u0, verified-reports: u0, total-verifications: u0, 
              reputation-score: u50, last-activity: u0 }
            (map-get? member-reputation member)
        ))
        (new-score (if (> score-change 0)
            (+ (get reputation-score current-rep) (to-uint score-change))
            (if (>= (get reputation-score current-rep) (to-uint (- 0 score-change)))
                (- (get reputation-score current-rep) (to-uint (- 0 score-change)))
                u0
            )
        ))
    )
        (map-set member-reputation member
            (merge current-rep 
                { reputation-score: new-score, last-activity: block-height }
            )
        )
        (ok new-score)
    )
)

;; ===========================================
;; PUBLIC FUNCTIONS
;; ===========================================

;; Create a new neighborhood watch
(define-public (create-watch (name (string-ascii 100)) (area-radius uint))
    (let (
        (watch-id (increment-watch-id))
        (creator tx-sender)
    )
        (asserts! (> (len name) u0) ERR-INVALID-INPUT)
        (asserts! (<= (len name) MAX-WATCH-NAME-LENGTH) ERR-INVALID-INPUT)
        (asserts! (> area-radius u0) ERR-INVALID-INPUT)
        
        ;; Create the watch
        (map-set neighborhood-watches watch-id
            {
                name: name,
                creator: creator,
                area-radius: area-radius,
                created-at: block-height,
                active: true,
                member-count: u1
            }
        )
        
        ;; Add creator as admin member
        (map-set watch-members { watch-id: watch-id, member: creator }
            {
                joined-at: block-height,
                is-admin: true,
                reputation-in-watch: u100
            }
        )
        
        ;; Initialize creator's global reputation if not exists
        (if (is-none (map-get? member-reputation creator))
            (map-set member-reputation creator
                {
                    total-reports: u0,
                    verified-reports: u0,
                    total-verifications: u0,
                    reputation-score: u50,
                    last-activity: block-height
                }
            )
            true
        )
        
        (ok watch-id)
    )
)

;; Join a neighborhood watch
(define-public (join-watch (watch-id uint))
    (let (
        (watch-data (unwrap! (map-get? neighborhood-watches watch-id) ERR-WATCH-NOT-FOUND))
        (member tx-sender)
    )
        (asserts! (get active watch-data) ERR-WATCH-NOT-FOUND)
        (asserts! (is-none (map-get? watch-members { watch-id: watch-id, member: member })) ERR-INVALID-INPUT)
        
        ;; Add member to watch
        (map-set watch-members { watch-id: watch-id, member: member }
            {
                joined-at: block-height,
                is-admin: false,
                reputation-in-watch: u25
            }
        )
        
        ;; Update watch member count
        (map-set neighborhood-watches watch-id
            (merge watch-data { member-count: (+ (get member-count watch-data) u1) })
        )
        
        ;; Initialize member's global reputation if not exists
        (if (is-none (map-get? member-reputation member))
            (map-set member-reputation member
                {
                    total-reports: u0,
                    verified-reports: u0,
                    total-verifications: u0,
                    reputation-score: u50,
                    last-activity: block-height
                }
            )
            true
        )
        
        (ok true)
    )
)

;; Report a security incident
(define-public (report-incident 
    (watch-id uint) 
    (description (string-ascii 500)) 
    (incident-type (string-ascii 50))
    (severity uint)
)
    (let (
        (incident-id (increment-incident-id))
        (reporter tx-sender)
        (watch-data (unwrap! (map-get? neighborhood-watches watch-id) ERR-WATCH-NOT-FOUND))
        (member-data (unwrap! (map-get? watch-members { watch-id: watch-id, member: reporter }) ERR-NOT-AUTHORIZED))
    )
        (asserts! (get active watch-data) ERR-WATCH-NOT-FOUND)
        (asserts! (> (len description) u0) ERR-INVALID-INPUT)
        (asserts! (<= (len description) MAX-DESCRIPTION-LENGTH) ERR-INVALID-INPUT)
        (asserts! (> (len incident-type) u0) ERR-INVALID-INPUT)
        (asserts! (and (>= severity u1) (<= severity u5)) ERR-INVALID-INPUT)
        
        ;; Create incident report
        (map-set incidents incident-id
            {
                watch-id: watch-id,
                reporter: reporter,
                description: description,
                incident-type: incident-type,
                reported-at: block-height,
                verification-count: u0,
                verified: false,
                severity: severity
            }
        )
        
        ;; Update reporter's reputation and stats
        (let (
            (current-rep (default-to 
                { total-reports: u0, verified-reports: u0, total-verifications: u0, 
                  reputation-score: u50, last-activity: u0 }
                (map-get? member-reputation reporter)
            ))
        )
            (map-set member-reputation reporter
                (merge current-rep 
                    {
                        total-reports: (+ (get total-reports current-rep) u1),
                        reputation-score: (+ (get reputation-score current-rep) REPUTATION-REWARD-REPORT),
                        last-activity: block-height
                    }
                )
            )
        )
        
        (ok incident-id)
    )
)

;; Verify an incident report
(define-public (verify-incident (incident-id uint) (is-valid bool) (comment (string-ascii 200)))
    (let (
        (verifier tx-sender)
        (incident-data (unwrap! (map-get? incidents incident-id) ERR-INCIDENT-NOT-FOUND))
        (watch-id (get watch-id incident-data))
        (member-data (unwrap! (map-get? watch-members { watch-id: watch-id, member: verifier }) ERR-NOT-AUTHORIZED))
        (verifier-rep (default-to 
            { total-reports: u0, verified-reports: u0, total-verifications: u0, 
              reputation-score: u50, last-activity: u0 }
            (map-get? member-reputation verifier)
        ))
    )
        ;; Ensure verifier has sufficient reputation
        (asserts! (>= (get reputation-score verifier-rep) MIN-REPUTATION-TO-VERIFY) ERR-INSUFFICIENT-REPUTATION)
        
        ;; Ensure not already verified by this user
        (asserts! (is-none (map-get? incident-verifications { incident-id: incident-id, verifier: verifier })) ERR-ALREADY-VERIFIED)
        
        ;; Ensure verifier is not the reporter
        (asserts! (not (is-eq verifier (get reporter incident-data))) ERR-NOT-AUTHORIZED)
        
        ;; Record verification
        (map-set incident-verifications { incident-id: incident-id, verifier: verifier }
            {
                verified-at: block-height,
                is-valid: is-valid,
                comment: comment
            }
        )
        
        ;; Update incident verification count
        (let (
            (new-count (+ (get verification-count incident-data) u1))
            (verified-status (>= new-count u3)) ;; Consider verified after 3 confirmations
        )
            (map-set incidents incident-id
                (merge incident-data 
                    {
                        verification-count: new-count,
                        verified: verified-status
                    }
                )
            )
            
            ;; Update verifier's reputation
            (map-set member-reputation verifier
                (merge verifier-rep 
                    {
                        total-verifications: (+ (get total-verifications verifier-rep) u1),
                        reputation-score: (+ (get reputation-score verifier-rep) REPUTATION-REWARD-VERIFY),
                        last-activity: block-height
                    }
                )
            )
            
            ;; If incident is now verified and valid, update reporter's verified count
            (if (and verified-status is-valid)
                (let (
                    (reporter-rep (default-to 
                        { total-reports: u0, verified-reports: u0, total-verifications: u0, 
                          reputation-score: u50, last-activity: u0 }
                        (map-get? member-reputation (get reporter incident-data))
                    ))
                )
                    (map-set member-reputation (get reporter incident-data)
                        (merge reporter-rep 
                            {
                                verified-reports: (+ (get verified-reports reporter-rep) u1)
                            }
                        )
                    )
                )
                true
            )
        )
        
        (ok true)
    )
)

;; ===========================================
;; READ-ONLY FUNCTIONS
;; ===========================================

;; Get watch information
(define-read-only (get-watch (watch-id uint))
    (map-get? neighborhood-watches watch-id)
)

;; Get incident information
(define-read-only (get-incident (incident-id uint))
    (map-get? incidents incident-id)
)

;; Get member information for a watch
(define-read-only (get-watch-member (watch-id uint) (member principal))
    (map-get? watch-members { watch-id: watch-id, member: member })
)

;; Get member's global reputation
(define-read-only (get-member-reputation (member principal))
    (default-to 
        { total-reports: u0, verified-reports: u0, total-verifications: u0, 
          reputation-score: u50, last-activity: u0 }
        (map-get? member-reputation member)
    )
)

;; Get incident verification
(define-read-only (get-incident-verification (incident-id uint) (verifier principal))
    (map-get? incident-verifications { incident-id: incident-id, verifier: verifier })
)

;; Get current counters
(define-read-only (get-watch-counter)
    (var-get watch-id-counter)
)

(define-read-only (get-incident-counter)
    (var-get incident-id-counter)
)

;; Check if user is member of a watch
(define-read-only (is-watch-member (watch-id uint) (member principal))
    (is-some (map-get? watch-members { watch-id: watch-id, member: member }))
)
