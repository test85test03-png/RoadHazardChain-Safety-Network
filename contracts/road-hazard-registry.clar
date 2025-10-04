;; Road Hazard Registry Contract
;; This contract manages the registration and tracking of road hazards
;; including potholes, debris, and infrastructure damage

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-HAZARD-NOT-FOUND (err u404))
(define-constant ERR-INVALID-COORDINATES (err u400))
(define-constant ERR-INVALID-SEVERITY (err u402))
(define-constant ERR-ALREADY-EXISTS (err u409))
(define-constant ERR-INVALID-STATUS (err u403))

;; Contract owner (deployer)
(define-constant CONTRACT-OWNER tx-sender)

;; Hazard types
(define-constant HAZARD-TYPE-POTHOLE u1)
(define-constant HAZARD-TYPE-DEBRIS u2)
(define-constant HAZARD-TYPE-INFRASTRUCTURE u3)
(define-constant HAZARD-TYPE-SIGNAGE u4)
(define-constant HAZARD-TYPE-OTHER u5)

;; Hazard status constants
(define-constant STATUS-REPORTED u1)
(define-constant STATUS-VERIFIED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-CLOSED u5)

;; Severity levels (1-5, 5 being most severe)
(define-constant SEVERITY-MIN u1)
(define-constant SEVERITY-MAX u5)

;; Data structures for location coordinates
(define-map hazard-locations
  { hazard-id: uint }
  { 
    latitude: int,
    longitude: int,
    precision: uint  ;; precision level for coordinates
  }
)

;; Main hazard registry
(define-map hazard-registry
  { hazard-id: uint }
  {
    reporter: principal,
    hazard-type: uint,
    severity: uint,
    status: uint,
    description: (string-utf8 500),
    reported-at: uint,
    last-updated: uint,
    verification-count: uint,
    assigned-crew: (optional principal)
  }
)

;; Reporter statistics
(define-map reporter-stats
  { reporter: principal }
  {
    total-reports: uint,
    verified-reports: uint,
    reputation-score: uint
  }
)

;; Hazard counter for unique IDs
(define-data-var next-hazard-id uint u1)

;; Total hazards counter
(define-data-var total-hazards uint u0)

;; Administrative functions
(define-data-var admin-list (list 10 principal) (list CONTRACT-OWNER))

;; Helper function to check if caller is admin
(define-private (is-admin (caller principal))
  (is-some (index-of (var-get admin-list) caller))
)

;; Helper function to validate coordinates
(define-private (validate-coordinates (lat int) (lng int))
  (and
    (and (>= lat -90000000) (<= lat 90000000))  ;; latitude range in microdegrees
    (and (>= lng -180000000) (<= lng 180000000)) ;; longitude range in microdegrees
  )
)

;; Helper function to validate severity
(define-private (validate-severity (severity uint))
  (and (>= severity SEVERITY-MIN) (<= severity SEVERITY-MAX))
)

;; Helper function to validate hazard type
(define-private (validate-hazard-type (hazard-type uint))
  (and (>= hazard-type u1) (<= hazard-type u5))
)

;; Helper function to calculate reputation score
(define-private (calculate-reputation-score (total uint) (verified uint))
  (if (is-eq total u0)
    u0
    (/ (* verified u100) total)
  )
)

;; Public function to report a new hazard
(define-public (report-hazard 
  (latitude int)
  (longitude int)
  (hazard-type uint)
  (severity uint)
  (description (string-utf8 500))
)
  (let 
    (
      (hazard-id (var-get next-hazard-id))
      (reporter tx-sender)
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Validate inputs
    (asserts! (validate-coordinates latitude longitude) ERR-INVALID-COORDINATES)
    (asserts! (validate-severity severity) ERR-INVALID-SEVERITY)
    (asserts! (validate-hazard-type hazard-type) ERR-INVALID-STATUS)
    
    ;; Store location data
    (map-set hazard-locations
      { hazard-id: hazard-id }
      {
        latitude: latitude,
        longitude: longitude,
        precision: u6  ;; default precision
      }
    )
    
    ;; Store hazard data
    (map-set hazard-registry
      { hazard-id: hazard-id }
      {
        reporter: reporter,
        hazard-type: hazard-type,
        severity: severity,
        status: STATUS-REPORTED,
        description: description,
        reported-at: current-time,
        last-updated: current-time,
        verification-count: u0,
        assigned-crew: none
      }
    )
    
    ;; Update reporter statistics
    (let 
      (
        (current-stats (default-to 
          { total-reports: u0, verified-reports: u0, reputation-score: u0 }
          (map-get? reporter-stats { reporter: reporter })
        ))
        (new-total (+ (get total-reports current-stats) u1))
      )
      (map-set reporter-stats
        { reporter: reporter }
        {
          total-reports: new-total,
          verified-reports: (get verified-reports current-stats),
          reputation-score: (calculate-reputation-score 
            new-total 
            (get verified-reports current-stats)
          )
        }
      )
    )
    
    ;; Increment counters
    (var-set next-hazard-id (+ hazard-id u1))
    (var-set total-hazards (+ (var-get total-hazards) u1))
    
    (ok hazard-id)
  )
)

;; Public function to update hazard status (admin only)
(define-public (update-hazard-status (hazard-id uint) (new-status uint))
  (let 
    (
      (hazard (unwrap! (map-get? hazard-registry { hazard-id: hazard-id }) ERR-HAZARD-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Validate new status
    (asserts! (and (>= new-status u1) (<= new-status u5)) ERR-INVALID-STATUS)
    
    ;; Update hazard status
    (map-set hazard-registry
      { hazard-id: hazard-id }
      (merge hazard {
        status: new-status,
        last-updated: current-time
      })
    )
    
    (ok true)
  )
)

;; Public function to assign maintenance crew (admin only)
(define-public (assign-maintenance-crew (hazard-id uint) (crew-principal principal))
  (let 
    (
      (hazard (unwrap! (map-get? hazard-registry { hazard-id: hazard-id }) ERR-HAZARD-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Update hazard with assigned crew
    (map-set hazard-registry
      { hazard-id: hazard-id }
      (merge hazard {
        assigned-crew: (some crew-principal),
        status: STATUS-IN-PROGRESS,
        last-updated: current-time
      })
    )
    
    (ok true)
  )
)

;; Public function to increment verification count
(define-public (increment-verification (hazard-id uint))
  (let 
    (
      (hazard (unwrap! (map-get? hazard-registry { hazard-id: hazard-id }) ERR-HAZARD-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Update verification count
    (map-set hazard-registry
      { hazard-id: hazard-id }
      (merge hazard {
        verification-count: (+ (get verification-count hazard) u1),
        last-updated: current-time
      })
    )
    
    (ok true)
  )
)

;; Read-only function to get hazard details
(define-read-only (get-hazard-details (hazard-id uint))
  (map-get? hazard-registry { hazard-id: hazard-id })
)

;; Read-only function to get hazard location
(define-read-only (get-hazard-location (hazard-id uint))
  (map-get? hazard-locations { hazard-id: hazard-id })
)

;; Read-only function to get reporter statistics
(define-read-only (get-reporter-stats (reporter principal))
  (map-get? reporter-stats { reporter: reporter })
)

;; Read-only function to get total hazards count
(define-read-only (get-total-hazards)
  (var-get total-hazards)
)

;; Read-only function to get next hazard ID
(define-read-only (get-next-hazard-id)
  (var-get next-hazard-id)
)

;; Read-only function to check admin status
(define-read-only (check-admin-status (user principal))
  (is-admin user)
)

;; Public function to add admin (existing admin only)
(define-public (add-admin (new-admin principal))
  (let 
    (
      (current-admins (var-get admin-list))
    )
    ;; Check if caller is admin
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Check if new admin already exists
    (asserts! (is-none (index-of current-admins new-admin)) ERR-ALREADY-EXISTS)
    
    ;; Add new admin to the list
    (var-set admin-list (unwrap-panic (as-max-len? (append current-admins new-admin) u10)))
    
    (ok true)
  )
)

;; Read-only function to get admin list
(define-read-only (get-admin-list)
  (var-get admin-list)
)

;; title: road-hazard-registry
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

