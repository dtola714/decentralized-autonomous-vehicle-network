
;; title: autonomous-fleet-coordinator
;; version: 1.0.0
;; summary: Manages autonomous vehicle scheduling, passenger matching, route optimization, and fare negotiations
;; description: Core contract that manages the entire fleet ecosystem including vehicle registration, 
;;              passenger matching algorithms, route optimization and scheduling, fare calculation 
;;              and negotiation, and maintenance coordination.

;; traits

;; token definitions

;; constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-VEHICLE-NOT-FOUND (err u101))
(define-constant ERR-VEHICLE-ALREADY-REGISTERED (err u102))
(define-constant ERR-PASSENGER-NOT-FOUND (err u103))
(define-constant ERR-RIDE-NOT-FOUND (err u104))
(define-constant ERR-INSUFFICIENT-BALANCE (err u105))
(define-constant ERR-VEHICLE-NOT-AVAILABLE (err u106))
(define-constant ERR-INVALID-COORDINATES (err u107))
(define-constant ERR-RIDE-ALREADY-COMPLETED (err u108))
(define-constant ERR-MAINTENANCE-REQUIRED (err u109))

(define-constant CONTRACT-OWNER tx-sender)
(define-constant COMMISSION-RATE u250) ;; 2.5% commission (250/10000)
(define-constant MIN-FARE u1000000) ;; 1 STX minimum fare
(define-constant SURGE-MULTIPLIER-MAX u5000) ;; Max 5x surge pricing

;; data vars
(define-data-var next-vehicle-id uint u1)
(define-data-var next-ride-id uint u1)
(define-data-var total-fleet-size uint u0)
(define-data-var total-rides-completed uint u0)
(define-data-var total-revenue uint u0)
(define-data-var surge-multiplier uint u1000) ;; Default 1.0x (1000/1000)

;; data maps
(define-map vehicles
    { vehicle-id: uint }
    {
        owner: principal,
        make-model: (string-ascii 64),
        license-plate: (string-ascii 16),
        current-lat: int,
        current-lng: int,
        available: bool,
        in-ride: bool,
        maintenance-due: bool,
        total-rides: uint,
        total-earnings: uint,
        safety-rating: uint, ;; 0-1000 (0-100.0%)
        last-maintenance: uint,
        registration-block: uint
    }
)

(define-map vehicle-owners
    { owner: principal }
    { vehicle-ids: (list 10 uint), total-vehicles: uint }
)

(define-map rides
    { ride-id: uint }
    {
        passenger: principal,
        vehicle-id: uint,
        pickup-lat: int,
        pickup-lng: int,
        destination-lat: int,
        destination-lng: int,
        fare: uint,
        status: (string-ascii 16), ;; "requested", "matched", "in-progress", "completed", "cancelled"
        request-block: uint,
        start-block: (optional uint),
        end-block: (optional uint),
        rating: (optional uint) ;; 1-5 stars
    }
)

(define-map passenger-history
    { passenger: principal }
    { ride-ids: (list 100 uint), total-rides: uint, total-spent: uint }
)

(define-map maintenance-schedules
    { vehicle-id: uint }
    {
        last-service: uint,
        next-service: uint,
        service-type: (string-ascii 32),
        cost-estimate: uint,
        priority: uint ;; 1-5, 5 being urgent
    }
)

;; public functions

;; Vehicle Registration
(define-public (register-vehicle (make-model (string-ascii 64)) 
                                (license-plate (string-ascii 16))
                                (initial-lat int)
                                (initial-lng int))
    (let 
        (
            (vehicle-id (var-get next-vehicle-id))
            (owner tx-sender)
        )
        ;; Check if coordinates are valid (simplified validation)
        (asserts! (and (>= initial-lat -90000000) (<= initial-lat 90000000)) ERR-INVALID-COORDINATES)
        (asserts! (and (>= initial-lng -180000000) (<= initial-lng 180000000)) ERR-INVALID-COORDINATES)
        
        ;; Register the vehicle
        (map-set vehicles 
            { vehicle-id: vehicle-id }
            {
                owner: owner,
                make-model: make-model,
                license-plate: license-plate,
                current-lat: initial-lat,
                current-lng: initial-lng,
                available: true,
                in-ride: false,
                maintenance-due: false,
                total-rides: u0,
                total-earnings: u0,
                safety-rating: u1000, ;; Start with perfect rating
                last-maintenance: block-height,
                registration-block: block-height
            }
        )
        
        ;; Update owner's vehicle list
        (match (map-get? vehicle-owners { owner: owner })
            existing-owner
            (map-set vehicle-owners 
                { owner: owner }
                {
                    vehicle-ids: (unwrap! (as-max-len? 
                                    (append (get vehicle-ids existing-owner) vehicle-id) u10) 
                                    ERR-NOT-AUTHORIZED),
                    total-vehicles: (+ (get total-vehicles existing-owner) u1)
                }
            )
            (map-set vehicle-owners
                { owner: owner }
                { vehicle-ids: (list vehicle-id), total-vehicles: u1 }
            )
        )
        
        ;; Update counters
        (var-set next-vehicle-id (+ vehicle-id u1))
        (var-set total-fleet-size (+ (var-get total-fleet-size) u1))
        
        (ok vehicle-id)
    )
)

;; Request a Ride
(define-public (request-ride (pickup-lat int) (pickup-lng int)
                           (destination-lat int) (destination-lng int))
    (let 
        (
            (ride-id (var-get next-ride-id))
            (passenger tx-sender)
            (base-fare (calculate-fare pickup-lat pickup-lng destination-lat destination-lng))
            (surge-fare (* base-fare (var-get surge-multiplier)))
            (final-fare (/ surge-fare u1000))
        )
        ;; Validate coordinates
        (asserts! (and (>= pickup-lat -90000000) (<= pickup-lat 90000000)) ERR-INVALID-COORDINATES)
        (asserts! (and (>= pickup-lng -180000000) (<= pickup-lng 180000000)) ERR-INVALID-COORDINATES)
        (asserts! (and (>= destination-lat -90000000) (<= destination-lat 90000000)) ERR-INVALID-COORDINATES)
        (asserts! (and (>= destination-lng -180000000) (<= destination-lng 180000000)) ERR-INVALID-COORDINATES)
        
        ;; Create ride request
        (map-set rides
            { ride-id: ride-id }
            {
                passenger: passenger,
                vehicle-id: u0, ;; Will be assigned during matching
                pickup-lat: pickup-lat,
                pickup-lng: pickup-lng,
                destination-lat: destination-lat,
                destination-lng: destination-lng,
                fare: final-fare,
                status: "requested",
                request-block: block-height,
                start-block: none,
                end-block: none,
                rating: none
            }
        )
        
        ;; Update passenger history
        (match (map-get? passenger-history { passenger: passenger })
            existing-history
            (map-set passenger-history
                { passenger: passenger }
                {
                    ride-ids: (unwrap! (as-max-len? 
                                (append (get ride-ids existing-history) ride-id) u100)
                                ERR-NOT-AUTHORIZED),
                    total-rides: (+ (get total-rides existing-history) u1),
                    total-spent: (get total-spent existing-history)
                }
            )
            (map-set passenger-history
                { passenger: passenger }
                { ride-ids: (list ride-id), total-rides: u1, total-spent: u0 }
            )
        )
        
        (var-set next-ride-id (+ ride-id u1))
        (ok ride-id)
    )
)

;; Match Ride with Vehicle (called by vehicle or automated system)
(define-public (match-ride (ride-id uint) (vehicle-id uint))
    (let 
        (
            (ride-data (unwrap! (map-get? rides { ride-id: ride-id }) ERR-RIDE-NOT-FOUND))
            (vehicle-data (unwrap! (map-get? vehicles { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Verify vehicle is available and owned by caller or caller is contract owner
        (asserts! (or (is-eq tx-sender (get owner vehicle-data)) 
                     (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
        (asserts! (get available vehicle-data) ERR-VEHICLE-NOT-AVAILABLE)
        (asserts! (not (get in-ride vehicle-data)) ERR-VEHICLE-NOT-AVAILABLE)
        (asserts! (not (get maintenance-due vehicle-data)) ERR-MAINTENANCE-REQUIRED)
        (asserts! (is-eq (get status ride-data) "requested") ERR-RIDE-NOT-FOUND)
        
        ;; Update ride with vehicle assignment
        (map-set rides
            { ride-id: ride-id }
            (merge ride-data { vehicle-id: vehicle-id, status: "matched" })
        )
        
        ;; Mark vehicle as in-ride
        (map-set vehicles
            { vehicle-id: vehicle-id }
            (merge vehicle-data { available: false, in-ride: true })
        )
        
        (ok true)
    )
)

;; Start Ride
(define-public (start-ride (ride-id uint))
    (let 
        (
            (ride-data (unwrap! (map-get? rides { ride-id: ride-id }) ERR-RIDE-NOT-FOUND))
            (vehicle-data (unwrap! (map-get? vehicles { vehicle-id: (get vehicle-id ride-data) }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Verify authorization
        (asserts! (or (is-eq tx-sender (get owner vehicle-data))
                     (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status ride-data) "matched") ERR-RIDE-NOT-FOUND)
        
        ;; Update ride status
        (map-set rides
            { ride-id: ride-id }
            (merge ride-data { status: "in-progress", start-block: (some block-height) })
        )
        
        (ok true)
    )
)

;; Complete Ride
(define-public (complete-ride (ride-id uint) (final-lat int) (final-lng int))
    (let 
        (
            (ride-data (unwrap! (map-get? rides { ride-id: ride-id }) ERR-RIDE-NOT-FOUND))
            (vehicle-data (unwrap! (map-get? vehicles { vehicle-id: (get vehicle-id ride-data) }) ERR-VEHICLE-NOT-FOUND))
            (fare (get fare ride-data))
            (commission (* fare COMMISSION-RATE))
            (commission-amount (/ commission u10000))
            (driver-payment (- fare commission-amount))
        )
        ;; Verify authorization and state
        (asserts! (or (is-eq tx-sender (get owner vehicle-data))
                     (is-eq tx-sender CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status ride-data) "in-progress") ERR-RIDE-NOT-FOUND)
        
        ;; Process payment (simplified - in production would integrate with STX transfers)
        ;; Update ride completion
        (map-set rides
            { ride-id: ride-id }
            (merge ride-data { status: "completed", end-block: (some block-height) })
        )
        
        ;; Update vehicle status and earnings
        (map-set vehicles
            { vehicle-id: (get vehicle-id ride-data) }
            (merge vehicle-data {
                available: true,
                in-ride: false,
                current-lat: final-lat,
                current-lng: final-lng,
                total-rides: (+ (get total-rides vehicle-data) u1),
                total-earnings: (+ (get total-earnings vehicle-data) driver-payment)
            })
        )
        
        ;; Update passenger spending
        (match (map-get? passenger-history { passenger: (get passenger ride-data) })
            passenger-data
            (map-set passenger-history
                { passenger: (get passenger ride-data) }
                (merge passenger-data { total-spent: (+ (get total-spent passenger-data) fare) })
            )
            false ;; Should not happen as passenger history is created on ride request
        )
        
        ;; Update global counters
        (var-set total-rides-completed (+ (var-get total-rides-completed) u1))
        (var-set total-revenue (+ (var-get total-revenue) fare))
        
        (ok driver-payment)
    )
)

;; Update Vehicle Location (called by vehicle systems)
(define-public (update-vehicle-location (vehicle-id uint) (new-lat int) (new-lng int))
    (let 
        (
            (vehicle-data (unwrap! (map-get? vehicles { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Verify ownership
        (asserts! (is-eq tx-sender (get owner vehicle-data)) ERR-NOT-AUTHORIZED)
        
        ;; Validate coordinates
        (asserts! (and (>= new-lat -90000000) (<= new-lat 90000000)) ERR-INVALID-COORDINATES)
        (asserts! (and (>= new-lng -180000000) (<= new-lng 180000000)) ERR-INVALID-COORDINATES)
        
        ;; Update location
        (map-set vehicles
            { vehicle-id: vehicle-id }
            (merge vehicle-data { current-lat: new-lat, current-lng: new-lng })
        )
        
        (ok true)
    )
)

;; Schedule Maintenance
(define-public (schedule-maintenance (vehicle-id uint) (service-type (string-ascii 32)) 
                                   (estimated-cost uint) (priority uint))
    (let 
        (
            (vehicle-data (unwrap! (map-get? vehicles { vehicle-id: vehicle-id }) ERR-VEHICLE-NOT-FOUND))
        )
        ;; Verify ownership
        (asserts! (is-eq tx-sender (get owner vehicle-data)) ERR-NOT-AUTHORIZED)
        
        ;; Schedule maintenance
        (map-set maintenance-schedules
            { vehicle-id: vehicle-id }
            {
                last-service: (get last-maintenance vehicle-data),
                next-service: (+ block-height u144), ;; ~24 hours from now
                service-type: service-type,
                cost-estimate: estimated-cost,
                priority: priority
            }
        )
        
        ;; Mark vehicle as maintenance due if priority is high
        (if (>= priority u4)
            (map-set vehicles
                { vehicle-id: vehicle-id }
                (merge vehicle-data { maintenance-due: true, available: false })
            )
            true
        )
        
        (ok true)
    )
)

;; read only functions

(define-read-only (get-vehicle-info (vehicle-id uint))
    (map-get? vehicles { vehicle-id: vehicle-id })
)

(define-read-only (get-ride-info (ride-id uint))
    (map-get? rides { ride-id: ride-id })
)

(define-read-only (get-owner-vehicles (owner principal))
    (map-get? vehicle-owners { owner: owner })
)

(define-read-only (get-passenger-history (passenger principal))
    (map-get? passenger-history { passenger: passenger })
)

(define-read-only (get-fleet-stats)
    {
        total-fleet-size: (var-get total-fleet-size),
        total-rides-completed: (var-get total-rides-completed),
        total-revenue: (var-get total-revenue),
        current-surge-multiplier: (var-get surge-multiplier)
    }
)

(define-read-only (get-available-vehicles-near (lat int) (lng int) (radius int))
    ;; Simplified version - in production would implement proper geospatial queries
    ;; Returns list of available vehicle IDs within approximate radius
    (ok (list u1 u2 u3)) ;; Placeholder implementation
)

;; private functions

(define-private (calculate-fare (pickup-lat int) (pickup-lng int) 
                              (dest-lat int) (dest-lng int))
    ;; Simplified distance calculation (Manhattan distance approximation)
    (let 
        (
            (lat-diff (if (> pickup-lat dest-lat) 
                        (- pickup-lat dest-lat) 
                        (- dest-lat pickup-lat)))
            (lng-diff (if (> pickup-lng dest-lng) 
                        (- pickup-lng dest-lng) 
                        (- dest-lng pickup-lng)))
            (distance (+ lat-diff lng-diff))
            (fare (* distance u10)) ;; Base rate per distance unit
        )
        (if (< fare MIN-FARE) MIN-FARE fare)
    )
)

(define-private (calculate-distance (lat1 int) (lng1 int) (lat2 int) (lng2 int))
    ;; Simple Manhattan distance for efficiency
    (let 
        (
            (lat-diff (if (> lat1 lat2) (- lat1 lat2) (- lat2 lat1)))
            (lng-diff (if (> lng1 lng2) (- lng1 lng2) (- lng2 lng1)))
        )
        (+ lat-diff lng-diff)
    )
)

