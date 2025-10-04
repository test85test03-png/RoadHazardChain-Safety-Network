;; Maintenance Coordination Tracking Contract
;; Coordinates repair responses and tracks completion for hazard resolution

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-WORK-ORDER-NOT-FOUND (err u404))
(define-constant ERR-INVALID-STATUS (err u400))
(define-constant ERR-ALREADY-CLAIMED (err u409))
(define-constant ERR-NOT-ASSIGNED (err u403))

;; Work order status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-ASSIGNED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-VERIFIED u5)

;; Work order records
(define-map work-orders
  { hazard-id: uint }
  {
    assigned-crew: (optional principal),
    status: uint,
    estimated-completion: uint,
    actual-completion: (optional uint),
    completion-notes: (string-utf8 300),
    created-at: uint,
    priority-level: uint
  }
)

;; Crew performance tracking
(define-map crew-performance
  { crew: principal }
  {
    total-assignments: uint,
    completed-work: uint,
    average-completion-time: uint,
    reputation-score: uint,
    on-time-completions: uint
  }
)

;; Work progress updates
(define-map work-progress
  { hazard-id: uint, update-id: uint }
  {
    updater: principal,
    progress-description: (string-utf8 200),
    timestamp: uint,
    completion-percentage: uint
  }
)

;; Progress update counter
(define-data-var next-update-id uint u1)

;; Admin list
(define-data-var admin-list (list 10 principal) (list tx-sender))

;; Helper function to check admin status
(define-private (is-admin (user principal))
  (is-some (index-of (var-get admin-list) user))
)

;; Public function to create work order
(define-public (create-work-order 
  (hazard-id uint)
  (priority-level uint)
  (estimated-days uint)
)
  (let 
    (
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (estimated-completion (+ current-time (* estimated-days u86400))) ;; days to seconds
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Check if work order doesn't already exist
    (asserts! (is-none (map-get? work-orders { hazard-id: hazard-id })) ERR-ALREADY-CLAIMED)
    
    ;; Create work order
    (map-set work-orders
      { hazard-id: hazard-id }
      {
        assigned-crew: none,
        status: STATUS-PENDING,
        estimated-completion: estimated-completion,
        actual-completion: none,
        completion-notes: u"",
        created-at: current-time,
        priority-level: priority-level
      }
    )
    
    (ok true)
  )
)

;; Public function to assign work to crew
(define-public (assign-work-to-crew (hazard-id uint) (crew principal))
  (let 
    (
      (work-order (unwrap! (map-get? work-orders { hazard-id: hazard-id }) ERR-WORK-ORDER-NOT-FOUND))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Update work order with assigned crew
    (map-set work-orders
      { hazard-id: hazard-id }
      (merge work-order {
        assigned-crew: (some crew),
        status: STATUS-ASSIGNED
      })
    )
    
    ;; Update crew statistics
    (let 
      (
        (crew-stats (default-to 
          { total-assignments: u0, completed-work: u0, average-completion-time: u0, reputation-score: u50, on-time-completions: u0 }
          (map-get? crew-performance { crew: crew })
        ))
      )
      (map-set crew-performance
        { crew: crew }
        (merge crew-stats {
          total-assignments: (+ (get total-assignments crew-stats) u1)
        })
      )
    )
    
    (ok true)
  )
)

;; Public function to start work (crew only)
(define-public (start-work (hazard-id uint))
  (let 
    (
      (work-order (unwrap! (map-get? work-orders { hazard-id: hazard-id }) ERR-WORK-ORDER-NOT-FOUND))
      (assigned-crew (unwrap! (get assigned-crew work-order) ERR-NOT-ASSIGNED))
    )
    ;; Check if caller is assigned crew
    (asserts! (is-eq tx-sender assigned-crew) ERR-NOT-AUTHORIZED)
    
    ;; Update status to in-progress
    (map-set work-orders
      { hazard-id: hazard-id }
      (merge work-order { status: STATUS-IN-PROGRESS })
    )
    
    (ok true)
  )
)

;; Public function to add progress update
(define-public (add-progress-update 
  (hazard-id uint)
  (progress-description (string-utf8 200))
  (completion-percentage uint)
)
  (let 
    (
      (work-order (unwrap! (map-get? work-orders { hazard-id: hazard-id }) ERR-WORK-ORDER-NOT-FOUND))
      (assigned-crew (unwrap! (get assigned-crew work-order) ERR-NOT-ASSIGNED))
      (update-id (var-get next-update-id))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Check if caller is assigned crew or admin
    (asserts! (or (is-eq tx-sender assigned-crew) (is-admin tx-sender)) ERR-NOT-AUTHORIZED)
    
    ;; Add progress update
    (map-set work-progress
      { hazard-id: hazard-id, update-id: update-id }
      {
        updater: tx-sender,
        progress-description: progress-description,
        timestamp: current-time,
        completion-percentage: completion-percentage
      }
    )
    
    ;; Increment update counter
    (var-set next-update-id (+ update-id u1))
    
    (ok update-id)
  )
)

;; Public function to complete work
(define-public (complete-work 
  (hazard-id uint)
  (completion-notes (string-utf8 300))
)
  (let 
    (
      (work-order (unwrap! (map-get? work-orders { hazard-id: hazard-id }) ERR-WORK-ORDER-NOT-FOUND))
      (assigned-crew (unwrap! (get assigned-crew work-order) ERR-NOT-ASSIGNED))
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
    ;; Check if caller is assigned crew
    (asserts! (is-eq tx-sender assigned-crew) ERR-NOT-AUTHORIZED)
    
    ;; Update work order as completed
    (map-set work-orders
      { hazard-id: hazard-id }
      (merge work-order {
        status: STATUS-COMPLETED,
        actual-completion: (some current-time),
        completion-notes: completion-notes
      })
    )
    
    ;; Update crew performance statistics
    (let 
      (
        (crew-stats (unwrap-panic (map-get? crew-performance { crew: assigned-crew })))
        (completion-time (- current-time (get created-at work-order)))
        (was-on-time (< current-time (get estimated-completion work-order)))
        (new-completed (+ (get completed-work crew-stats) u1))
        (new-avg-time (/ (+ (* (get average-completion-time crew-stats) (get completed-work crew-stats)) completion-time) new-completed))
        (new-on-time (if was-on-time (+ (get on-time-completions crew-stats) u1) (get on-time-completions crew-stats)))
      )
      (map-set crew-performance
        { crew: assigned-crew }
        (merge crew-stats {
          completed-work: new-completed,
          average-completion-time: new-avg-time,
          on-time-completions: new-on-time,
          reputation-score: (/ (* new-on-time u100) new-completed)
        })
      )
    )
    
    (ok true)
  )
)

;; Public function to verify completion (admin only)
(define-public (verify-completion (hazard-id uint))
  (let 
    (
      (work-order (unwrap! (map-get? work-orders { hazard-id: hazard-id }) ERR-WORK-ORDER-NOT-FOUND))
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Check if work is completed
    (asserts! (is-eq (get status work-order) STATUS-COMPLETED) ERR-INVALID-STATUS)
    
    ;; Update status to verified
    (map-set work-orders
      { hazard-id: hazard-id }
      (merge work-order { status: STATUS-VERIFIED })
    )
    
    (ok true)
  )
)

;; Read-only function to get work order details
(define-read-only (get-work-order (hazard-id uint))
  (map-get? work-orders { hazard-id: hazard-id })
)

;; Read-only function to get crew performance
(define-read-only (get-crew-performance (crew principal))
  (map-get? crew-performance { crew: crew })
)

;; Read-only function to get progress update
(define-read-only (get-progress-update (hazard-id uint) (update-id uint))
  (map-get? work-progress { hazard-id: hazard-id, update-id: update-id })
)

;; Read-only function to check work completion status
(define-read-only (is-work-completed (hazard-id uint))
  (match (map-get? work-orders { hazard-id: hazard-id })
    work-order
      (>= (get status work-order) STATUS-COMPLETED)
    false
  )
)

;; title: maintenance-coordination-tracking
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

