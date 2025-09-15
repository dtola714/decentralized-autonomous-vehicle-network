
;; title: vehicle-safety-compliance-monitor
;; version: 1.0.0
;; summary: Tracks autonomous vehicle safety metrics, manages insurance protocols, and ensures regulatory compliance
;; description: Ensures safety and regulatory compliance by tracking autonomous vehicle safety metrics,
;;              managing insurance protocols, handling accident reporting and claims processing,
;;              ensuring regulatory compliance verification, and coordinating emergency response.

;; traits

;; token definitions

;; constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-VEHICLE-NOT-FOUND (err u201))
(define-constant ERR-SAFETY-VIOLATION (err u202))
(define-constant ERR-INSURANCE-EXPIRED (err u203))
(define-constant ERR-INVALID-RATING (err u204))
(define-constant ERR-INCIDENT-NOT-FOUND (err u205))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u206))
(define-constant ERR-INSUFFICIENT-COVERAGE (err u207))
(define-constant ERR-EMERGENCY-ACTIVE (err u208))
(define-constant ERR-INVALID-COORDINATES (err u209))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant SAFETY-THRESHOLD u750) ;; 75% minimum safety rating
(define-constant INSURANCE-RENEWAL-BLOCKS u52560) ;; ~1 year in blocks (365 days)
(define-constant EMERGENCY-RESPONSE-TIME u6) ;; 6 blocks (~1 hour) response time
(define-constant MAX-CLAIM-AMOUNT u100000000000) ;; 100,000 STX max claim
(define-constant COMPLIANCE-CHECK-INTERVAL u1440) ;; Daily compliance checks

;; data vars
(define-data-var next-incident-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var total-incidents uint u0)
(define-data-var total-claims-paid uint u0)
(define-data-var total-vehicles-monitored uint u0)
(define-data-var emergency-response-active bool false)
(define-data-var last-compliance-check uint u0)

;; data maps
(define-map vehicle-safety-profiles
    { vehicle-id: uint }
    {
        safety-rating: uint, ;; 0-1000 (0-100.0%)
        last-inspection: uint,
        next-inspection: uint,
        miles-driven: uint,
        accidents-count: uint,
        violations-count: uint,
        emergency-stops: uint,
        ai-interventions: uint,
        certification-status: (string-ascii 16),
        last-safety-update: uint
    }
)

(define-map insurance-policies
    { vehicle-id: uint }
    {
        policy-id: (string-ascii 32),
        provider: (string-ascii 32),
        coverage-type: (string-ascii 16), ;; "comprehensive", "liability", "collision"
        coverage-amount: uint,
        premium-amount: uint,
        effective-date: uint,
        expiration-date: uint,
        claim-history: (list 20 uint),
        is-active: bool
    }
)

(define-map safety-incidents
    { incident-id: uint }
    {
        vehicle-id: uint,
        incident-type: (string-ascii 32), ;; "accident", "violation", "emergency", "malfunction"
        severity: uint, ;; 1-5, 5 being most severe
        location-lat: int,
        location-lng: int,
        timestamp: uint,
        description: (string-ascii 256),
        passengers-affected: uint,
        property-damage: uint,
        injuries-reported: bool,
        authorities-notified: bool,
        status: (string-ascii 16), ;; "open", "investigating", "resolved", "closed"
        assigned-investigator: (optional principal)
    }
)

(define-map insurance-claims
    { claim-id: uint }
    {
        incident-id: uint,
        vehicle-id: uint,
        claimant: principal,
        claim-amount: uint,
        claim-type: (string-ascii 32),
        submission-date: uint,
        approval-date: (optional uint),
        payout-date: (optional uint),
        status: (string-ascii 16), ;; "submitted", "reviewing", "approved", "denied", "paid"
        adjuster: (optional principal),
        notes: (string-ascii 512)
    }
)

(define-map regulatory-compliance
    { vehicle-id: uint }
    {
        license-status: (string-ascii 16), ;; "valid", "expired", "suspended", "revoked"
        last-dmv-check: uint,
        next-dmv-renewal: uint,
        federal-compliance: bool,
        state-compliance: bool,
        local-compliance: bool,
        certifications: (list 10 (string-ascii 32)),
        violations: (list 20 uint),
        compliance-score: uint ;; 0-1000
    }
)

(define-map emergency-contacts
    { vehicle-id: uint }
    {
        primary-contact: principal,
        emergency-services: (string-ascii 32),
        insurance-hotline: (string-ascii 32),
        manufacturer-support: (string-ascii 32),
        last-contact-test: uint
    }
)

;; public functions

;; Register Vehicle for Safety Monitoring
(define-public (register-vehicle-safety (vehicle-id uint) (initial-certification (string-ascii 16)))
    (begin
        ;; Initialize safety profile
        (map-set vehicle-safety-profiles
            { vehicle-id: vehicle-id }
            {
                safety-rating: u1000, ;; Start with perfect rating
                last-inspection: block-height,
                next-inspection: (+ block-height u2160), ;; ~15 days
                miles-driven: u0,
                accidents-count: u0,
                violations-count: u0,
                emergency-stops: u0,
                ai-interventions: u0,
                certification-status: initial-certification,
                last-safety-update: block-height
            }
        )
        
        ;; Initialize compliance record
        (map-set regulatory-compliance
            { vehicle-id: vehicle-id }
            {
                license-status: "valid",
                last-dmv-check: block-height,
                next-dmv-renewal: (+ block-height INSURANCE-RENEWAL-BLOCKS),
                federal-compliance: true,
                state-compliance: true,
                local-compliance: true,
                certifications: (list initial-certification),
                violations: (list),
                compliance-score: u1000
            }
        )
        
        (var-set total-vehicles-monitored (+ (var-get total-vehicles-monitored) u1))
        (ok true)
    )
)

;; Update Vehicle Safety Metrics
(define-public (update-safety-metrics (vehicle-id uint) (miles-increment uint) 
                                     (emergency-stops uint) (ai-interventions uint))
    (let 
        (
            (safety-data (unwrap! (map-get? vehicle-safety-profiles { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Calculate new safety rating based on performance
        (let 
            (
                (total-miles (+ (get miles-driven safety-data) miles-increment))
                (total-emergencies (+ (get emergency-stops safety-data) emergency-stops))
                (total-interventions (+ (get ai-interventions safety-data) ai-interventions))
                (new-rating (calculate-safety-rating total-miles total-emergencies total-interventions 
                                                   (get accidents-count safety-data)))
            )
            
            (map-set vehicle-safety-profiles
                { vehicle-id: vehicle-id }
                (merge safety-data {
                    miles-driven: total-miles,
                    emergency-stops: total-emergencies,
                    ai-interventions: total-interventions,
                    safety-rating: new-rating,
                    last-safety-update: block-height
                })
            )
            
            ;; Check if safety threshold is violated
            (if (< new-rating SAFETY-THRESHOLD)
                (try! (flag-safety-violation vehicle-id "low-safety-rating"))
                true
            )
            
            (ok new-rating)
        )
    )
)

;; Report Safety Incident
(define-public (report-incident (vehicle-id uint) (incident-type (string-ascii 32)) 
                               (severity uint) (location-lat int) (location-lng int)
                               (description (string-ascii 256)) (passengers-affected uint)
                               (property-damage uint) (injuries-reported bool))
    (let 
        (
            (incident-id (var-get next-incident-id))
            (safety-data (unwrap! (map-get? vehicle-safety-profiles { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Validate severity and coordinates
        (asserts! (and (>= severity u1) (<= severity u5)) ERR-INVALID-RATING)
        (asserts! (and (>= location-lat -90000000) (<= location-lat 90000000)) ERR-INVALID-COORDINATES)
        (asserts! (and (>= location-lng -180000000) (<= location-lng 180000000)) ERR-INVALID-COORDINATES)
        
        ;; Create incident record
        (map-set safety-incidents
            { incident-id: incident-id }
            {
                vehicle-id: vehicle-id,
                incident-type: incident-type,
                severity: severity,
                location-lat: location-lat,
                location-lng: location-lng,
                timestamp: block-height,
                description: description,
                passengers-affected: passengers-affected,
                property-damage: property-damage,
                injuries-reported: injuries-reported,
                authorities-notified: false,
                status: "open",
                assigned-investigator: none
            }
        )
        
        ;; Update vehicle safety profile
        (if (is-eq incident-type "accident")
            (map-set vehicle-safety-profiles
                { vehicle-id: vehicle-id }
                (merge safety-data { accidents-count: (+ (get accidents-count safety-data) u1) })
            )
            true
        )
        
        ;; Auto-trigger emergency response for severe incidents
        (if (>= severity u4)
            (try! (trigger-emergency-response incident-id))
            true
        )
        
        (var-set next-incident-id (+ incident-id u1))
        (var-set total-incidents (+ (var-get total-incidents) u1))
        
        (ok incident-id)
    )
)

;; Create Insurance Policy
(define-public (create-insurance-policy (vehicle-id uint) (policy-id (string-ascii 32))
                                       (provider (string-ascii 32)) (coverage-type (string-ascii 16))
                                       (coverage-amount uint) (premium-amount uint) (duration-blocks uint))
    (begin
        (map-set insurance-policies
            { vehicle-id: vehicle-id }
            {
                policy-id: policy-id,
                provider: provider,
                coverage-type: coverage-type,
                coverage-amount: coverage-amount,
                premium-amount: premium-amount,
                effective-date: block-height,
                expiration-date: (+ block-height duration-blocks),
                claim-history: (list),
                is-active: true
            }
        )
        
        (ok true)
    )
)

;; Submit Insurance Claim
(define-public (submit-claim (incident-id uint) (claim-amount uint) (claim-type (string-ascii 32)))
    (let 
        (
            (claim-id (var-get next-claim-id))
            (incident-data (unwrap! (map-get? safety-incidents { incident-id: incident-id }) ERR-INCIDENT-NOT-FOUND))
            (vehicle-id (get vehicle-id incident-data))
            (policy-data (unwrap! (map-get? insurance-policies { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Verify policy is active and claim is within coverage
        (asserts! (get is-active policy-data) ERR-INSURANCE-EXPIRED)
        (asserts! (<= claim-amount (get coverage-amount policy-data)) ERR-INSUFFICIENT-COVERAGE)
        (asserts! (<= claim-amount MAX-CLAIM-AMOUNT) ERR-INSUFFICIENT-COVERAGE)
        
        ;; Create claim record
        (map-set insurance-claims
            { claim-id: claim-id }
            {
                incident-id: incident-id,
                vehicle-id: vehicle-id,
                claimant: tx-sender,
                claim-amount: claim-amount,
                claim-type: claim-type,
                submission-date: block-height,
                approval-date: none,
                payout-date: none,
                status: "submitted",
                adjuster: none,
                notes: ""
            }
        )
        
        ;; Update policy claim history
        (map-set insurance-policies
            { vehicle-id: vehicle-id }
            (merge policy-data {
                claim-history: (unwrap! (as-max-len? 
                                (append (get claim-history policy-data) claim-id) u20)
                                ERR-NOT-AUTHORIZED)
            })
        )
        
        (var-set next-claim-id (+ claim-id u1))
        (ok claim-id)
    )
)

;; Process Insurance Claim (Admin Function)
(define-public (process-claim (claim-id uint) (approved bool) (adjuster principal) (notes (string-ascii 512)))
    (let 
        (
            (claim-data (unwrap! (map-get? insurance-claims { claim-id: claim-id }) ERR-INCIDENT-NOT-FOUND))
        )
        ;; Only authorized adjusters can process claims
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
        
        (if approved
            (begin
                ;; Approve and process payment
                (map-set insurance-claims
                    { claim-id: claim-id }
                    (merge claim-data {
                        status: "approved",
                        approval-date: (some block-height),
                        payout-date: (some block-height),
                        adjuster: (some adjuster),
                        notes: notes
                    })
                )
                (var-set total-claims-paid (+ (var-get total-claims-paid) (get claim-amount claim-data)))
            )
            ;; Deny claim
            (map-set insurance-claims
                { claim-id: claim-id }
                (merge claim-data {
                    status: "denied",
                    adjuster: (some adjuster),
                    notes: notes
                })
            )
        )
        
        (ok approved)
    )
)

;; Trigger Emergency Response
(define-public (trigger-emergency-response (incident-id uint))
    (let 
        (
            (incident-data (unwrap! (map-get? safety-incidents { incident-id: incident-id }) ERR-INCIDENT-NOT-FOUND))
        )
        ;; Mark incident as authorities notified
        (map-set safety-incidents
            { incident-id: incident-id }
            (merge incident-data {
                authorities-notified: true,
                status: "investigating",
                assigned-investigator: (some tx-sender)
            })
        )
        
        ;; Set emergency response active
        (var-set emergency-response-active true)
        
        (ok true)
    )
)

;; Conduct Compliance Check
(define-public (conduct-compliance-check (vehicle-id uint))
    (let 
        (
            (compliance-data (unwrap! (map-get? regulatory-compliance { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
            (safety-data (unwrap! (map-get? vehicle-safety-profiles { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Calculate compliance score based on multiple factors
        (let 
            (
                (safety-score (get safety-rating safety-data))
                (license-valid (if (is-eq (get license-status compliance-data) "valid") u1000 u0))
                (federal-ok (if (get federal-compliance compliance-data) u1000 u0))
                (state-ok (if (get state-compliance compliance-data) u1000 u0))
                (local-ok (if (get local-compliance compliance-data) u1000 u0))
                (avg-score (/ (+ safety-score license-valid federal-ok state-ok local-ok) u5))
            )
            
            (map-set regulatory-compliance
                { vehicle-id: vehicle-id }
                (merge compliance-data {
                    compliance-score: avg-score,
                    last-dmv-check: block-height
                })
            )
            
            ;; Flag non-compliant vehicles
            (if (< avg-score SAFETY-THRESHOLD)
                (try! (flag-safety-violation vehicle-id "compliance-failure"))
                true
            )
            
            (var-set last-compliance-check block-height)
            (ok avg-score)
        )
    )
)

;; read only functions

(define-read-only (get-safety-profile (vehicle-id uint))
    (map-get? vehicle-safety-profiles { vehicle-id: vehicle-id })
)

(define-read-only (get-insurance-policy (vehicle-id uint))
    (map-get? insurance-policies { vehicle-id: vehicle-id })
)

(define-read-only (get-incident-details (incident-id uint))
    (map-get? safety-incidents { incident-id: incident-id })
)

(define-read-only (get-claim-details (claim-id uint))
    (map-get? insurance-claims { claim-id: claim-id })
)

(define-read-only (get-compliance-status (vehicle-id uint))
    (map-get? regulatory-compliance { vehicle-id: vehicle-id })
)

(define-read-only (get-system-stats)
    {
        total-vehicles-monitored: (var-get total-vehicles-monitored),
        total-incidents: (var-get total-incidents),
        total-claims-paid: (var-get total-claims-paid),
        emergency-active: (var-get emergency-response-active),
        last-compliance-check: (var-get last-compliance-check)
    }
)

(define-read-only (is-vehicle-safe (vehicle-id uint))
    (match (map-get? vehicle-safety-profiles { vehicle-id: vehicle-id })
        safety-data
        (>= (get safety-rating safety-data) SAFETY-THRESHOLD)
        false
    )
)

(define-read-only (is-insurance-valid (vehicle-id uint))
    (match (map-get? insurance-policies { vehicle-id: vehicle-id })
        policy-data
        (and (get is-active policy-data) (> (get expiration-date policy-data) block-height))
        false
    )
)

;; private functions

(define-private (calculate-safety-rating (miles uint) (emergencies uint) (interventions uint) (accidents uint))
    ;; Sophisticated safety rating algorithm
    (let 
        (
            (base-rating u1000)
            (emergency-penalty (* emergencies u10))
            (intervention-penalty (* interventions u5))
            (accident-penalty (* accidents u100))
            (mile-bonus (if (> miles u100000) u50 u0)) ;; Bonus for high mileage without incidents
            (total-penalty (+ emergency-penalty intervention-penalty accident-penalty))
        )
        (if (> total-penalty base-rating)
            u0
            (+ (- base-rating total-penalty) mile-bonus)
        )
    )
)

(define-private (flag-safety-violation (vehicle-id uint) (violation-type (string-ascii 32)))
    (let 
        (
            (compliance-data (unwrap! (map-get? regulatory-compliance { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Add violation to compliance record
        (map-set regulatory-compliance
            { vehicle-id: vehicle-id }
            (merge compliance-data {
                violations: (unwrap! (as-max-len? 
                            (append (get violations compliance-data) (var-get total-incidents)) u20)
                            ERR-NOT-AUTHORIZED)
            })
        )
        
        ;; Create an incident for the violation
        (report-incident vehicle-id violation-type u3 0 0 violation-type u0 u0 false)
    )
)

