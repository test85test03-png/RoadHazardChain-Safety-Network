;; Hazard Verification System Contract
;; This contract manages community-driven hazard verification and prioritization
;; Prevents false reports and maintains data integrity

;; Constants for error handling
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-VERIFICATION-NOT-FOUND (err u404))
(define-constant ERR-INVALID-PRIORITY (err u400))
(define-constant ERR-ALREADY-VERIFIED (err u409))
(define-constant ERR-INSUFFICIENT-STAKE (err u402))
(define-constant ERR-INVALID-VOTE (err u403))
(define-constant ERR-VOTING-CLOSED (err u405))
(define-constant ERR-SELF-VERIFICATION (err u406))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Minimum stake required for verification (in microSTX)
(define-constant MIN-STAKE u1000000)  ;; 1 STX

;; Priority levels (1-5, 5 being highest priority)
(define-constant PRIORITY-MIN u1)
(define-constant PRIORITY-MAX u5)

;; Minimum verifications required for consensus
(define-constant MIN-VERIFICATIONS-FOR-CONSENSUS u3)

;; Maximum time for voting (in blocks)
(define-constant VOTING-PERIOD u1440)  ;; ~10 days at 10 min/block

;; Verification status constants
(define-constant VERIFICATION-PENDING u1)
(define-constant VERIFICATION-CONFIRMED u2)
(define-constant VERIFICATION-REJECTED u3)
(define-constant VERIFICATION-DISPUTED u4)

;; Verification records
(define-map verification-records
  { hazard-id: uint }
  {
    status: uint,
    total-votes: uint,
    confirm-votes: uint,
    reject-votes: uint,
    priority-sum: uint,
    average-priority: uint,
    voting-deadline: uint,
    created-at: uint,
    reporter: principal
  }
)

;; Individual verification votes
(define-map verification-votes
  { hazard-id: uint, voter: principal }
  {
    vote: bool,  ;; true for confirm, false for reject
    priority: uint,
    stake-amount: uint,
    voted-at: uint,
    reputation-weight: uint
  }
)

;; Validator stakes
(define-map validator-stakes
  { validator: principal }
  {
    total-staked: uint,
    locked-amount: uint,
    reputation-score: uint,
    total-verifications: uint,
    correct-verifications: uint
  }
)

;; Disputed verifications (for complex cases)
(define-map disputed-verifications
  { hazard-id: uint }
  {
    dispute-reason: (string-utf8 200),
    disputant: principal,
    disputed-at: uint,
    resolution-status: uint
  }
)

;; Helper function to check if validator has sufficient stake
(define-private (has-sufficient-stake (validator principal))
  (let 
    (
      (stake-info (default-to 
        { total-staked: u0, locked-amount: u0, reputation-score: u0, total-verifications: u0, correct-verifications: u0 }
        (map-get? validator-stakes { validator: validator })
      ))
      (available-stake (- (get total-staked stake-info) (get locked-amount stake-info)))
    )
    (>= available-stake MIN-STAKE)
  )
)

;; Helper function to calculate reputation weight
(define-private (calculate-reputation-weight (validator principal))
  (let 
    (
      (stake-info (default-to 
        { total-staked: u0, locked-amount: u0, reputation-score: u0, total-verifications: u0, correct-verifications: u0 }
        (map-get? validator-stakes { validator: validator })
      ))
    )
    ;; Reputation weight = (reputation_score / 100) + 1, capped at 3
    (let ((weight (+ u1 (/ (get reputation-score stake-info) u100))))
      (if (> weight u3) u3 weight))
  )
)

;; Helper function to validate priority
(define-private (validate-priority (priority uint))
  (and (>= priority PRIORITY-MIN) (<= priority PRIORITY-MAX))
)

;; Helper function to check if voting is still open
(define-private (is-voting-open (hazard-id uint))
  (match (map-get? verification-records { hazard-id: hazard-id })
    verification-record
      (and 
        (< stacks-block-height (get voting-deadline verification-record))
        (is-eq (get status verification-record) VERIFICATION-PENDING)
      )
    false
  )
)

;; Public function to stake tokens for verification participation
(define-public (stake-for-verification (amount uint))
  (let 
    (
      (staker tx-sender)
      (current-stake (default-to 
        { total-staked: u0, locked-amount: u0, reputation-score: u50, total-verifications: u0, correct-verifications: u0 }
        (map-get? validator-stakes { validator: staker })
      ))
    )
    ;; Transfer STX to contract
    (try! (stx-transfer? amount staker (as-contract tx-sender)))
    
    ;; Update stake record
    (map-set validator-stakes
      { validator: staker }
      (merge current-stake {
        total-staked: (+ (get total-staked current-stake) amount)
      })
    )
    
    (ok true)
  )
)

;; Public function to initiate verification for a hazard
(define-public (initiate-verification (hazard-id uint) (reporter principal))
  (let 
    (
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (voting-deadline (+ stacks-block-height VOTING-PERIOD))
    )
    ;; Check if verification already exists
    (asserts! (is-none (map-get? verification-records { hazard-id: hazard-id })) ERR-ALREADY-VERIFIED)
    
    ;; Create verification record
    (map-set verification-records
      { hazard-id: hazard-id }
      {
        status: VERIFICATION-PENDING,
        total-votes: u0,
        confirm-votes: u0,
        reject-votes: u0,
        priority-sum: u0,
        average-priority: u0,
        voting-deadline: voting-deadline,
        created-at: current-time,
        reporter: reporter
      }
    )
    
    (ok true)
  )
)

;; Public function to submit verification vote
(define-public (submit-verification-vote 
  (hazard-id uint)
  (vote bool)
  (priority uint)
)
  (let 
    (
      (voter tx-sender)
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (verification-record (unwrap! (map-get? verification-records { hazard-id: hazard-id }) ERR-VERIFICATION-NOT-FOUND))
      (reputation-weight (calculate-reputation-weight voter))
      (stake-info (unwrap! (map-get? validator-stakes { validator: voter }) ERR-INSUFFICIENT-STAKE))
    )
    ;; Validate inputs
    (asserts! (validate-priority priority) ERR-INVALID-PRIORITY)
    (asserts! (has-sufficient-stake voter) ERR-INSUFFICIENT-STAKE)
    (asserts! (is-voting-open hazard-id) ERR-VOTING-CLOSED)
    
    ;; Prevent self-verification
    (asserts! (not (is-eq voter (get reporter verification-record))) ERR-SELF-VERIFICATION)
    
    ;; Check if voter hasn't already voted
    (asserts! (is-none (map-get? verification-votes { hazard-id: hazard-id, voter: voter })) ERR-ALREADY-VERIFIED)
    
    ;; Lock stake for this verification
    (map-set validator-stakes
      { validator: voter }
      (merge stake-info {
        locked-amount: (+ (get locked-amount stake-info) MIN-STAKE)
      })
    )
    
    ;; Record the vote
    (map-set verification-votes
      { hazard-id: hazard-id, voter: voter }
      {
        vote: vote,
        priority: priority,
        stake-amount: MIN-STAKE,
        voted-at: current-time,
        reputation-weight: reputation-weight
      }
    )
    
    ;; Update verification record
    (let 
      (
        (new-total-votes (+ (get total-votes verification-record) u1))
        (new-confirm-votes (if vote (+ (get confirm-votes verification-record) reputation-weight) (get confirm-votes verification-record)))
        (new-reject-votes (if vote (get reject-votes verification-record) (+ (get reject-votes verification-record) reputation-weight)))
        (new-priority-sum (+ (get priority-sum verification-record) (* priority reputation-weight)))
        (new-average-priority (/ new-priority-sum (+ new-confirm-votes new-reject-votes)))
      )
      (map-set verification-records
        { hazard-id: hazard-id }
        (merge verification-record {
          total-votes: new-total-votes,
          confirm-votes: new-confirm-votes,
          reject-votes: new-reject-votes,
          priority-sum: new-priority-sum,
          average-priority: new-average-priority
        })
      )
    )
    
    ;; Check if consensus is reached
    (let 
      (
        (updated-record (unwrap-panic (map-get? verification-records { hazard-id: hazard-id })))
        (total-weighted-votes (+ (get confirm-votes updated-record) (get reject-votes updated-record)))
      )
      (if (>= total-weighted-votes MIN-VERIFICATIONS-FOR-CONSENSUS)
        (begin
          (if (> (get confirm-votes updated-record) (get reject-votes updated-record))
            ;; Hazard confirmed
            (map-set verification-records
              { hazard-id: hazard-id }
              (merge updated-record { status: VERIFICATION-CONFIRMED })
            )
            ;; Hazard rejected
            (map-set verification-records
              { hazard-id: hazard-id }
              (merge updated-record { status: VERIFICATION-REJECTED })
            )
          )
        )
        ;; Consensus not yet reached
        true
      )
    )
    
    (ok true)
  )
)

;; Public function to finalize verification (after voting period)
(define-public (finalize-verification (hazard-id uint))
  (let 
    (
      (verification-record (unwrap! (map-get? verification-records { hazard-id: hazard-id }) ERR-VERIFICATION-NOT-FOUND))
    )
    ;; Check if voting period has ended
    (asserts! (>= stacks-block-height (get voting-deadline verification-record)) ERR-VOTING-CLOSED)
    
    ;; Check if not already finalized
    (asserts! (is-eq (get status verification-record) VERIFICATION-PENDING) ERR-ALREADY-VERIFIED)
    
    ;; Finalize based on votes
    (let 
      (
        (total-weighted-votes (+ (get confirm-votes verification-record) (get reject-votes verification-record)))
      )
      (if (> (get confirm-votes verification-record) (get reject-votes verification-record))
        ;; Hazard confirmed
        (map-set verification-records
          { hazard-id: hazard-id }
          (merge verification-record { status: VERIFICATION-CONFIRMED })
        )
        ;; Hazard rejected
        (map-set verification-records
          { hazard-id: hazard-id }
          (merge verification-record { status: VERIFICATION-REJECTED })
        )
      )
    )
    
    (ok true)
  )
)

;; Public function to dispute a verification
(define-public (dispute-verification (hazard-id uint) (reason (string-utf8 200)))
  (let 
    (
      (disputant tx-sender)
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (verification-record (unwrap! (map-get? verification-records { hazard-id: hazard-id }) ERR-VERIFICATION-NOT-FOUND))
    )
    ;; Check if verification is finalized
    (asserts! (not (is-eq (get status verification-record) VERIFICATION-PENDING)) ERR-VOTING-CLOSED)
    
    ;; Check if disputant has sufficient stake
    (asserts! (has-sufficient-stake disputant) ERR-INSUFFICIENT-STAKE)
    
    ;; Record the dispute
    (map-set disputed-verifications
      { hazard-id: hazard-id }
      {
        dispute-reason: reason,
        disputant: disputant,
        disputed-at: current-time,
        resolution-status: u1  ;; pending resolution
      }
    )
    
    ;; Update verification status
    (map-set verification-records
      { hazard-id: hazard-id }
      (merge verification-record { status: VERIFICATION-DISPUTED })
    )
    
    (ok true)
  )
)

;; Read-only function to get verification record
(define-read-only (get-verification-record (hazard-id uint))
  (map-get? verification-records { hazard-id: hazard-id })
)

;; Read-only function to get vote details
(define-read-only (get-vote-details (hazard-id uint) (voter principal))
  (map-get? verification-votes { hazard-id: hazard-id, voter: voter })
)

;; Read-only function to get validator stake info
(define-read-only (get-validator-stake-info (validator principal))
  (map-get? validator-stakes { validator: validator })
)

;; Read-only function to check if hazard is verified
(define-read-only (is-hazard-verified (hazard-id uint))
  (match (map-get? verification-records { hazard-id: hazard-id })
    verification-record
      (is-eq (get status verification-record) VERIFICATION-CONFIRMED)
    false
  )
)

;; Read-only function to get hazard priority
(define-read-only (get-hazard-priority (hazard-id uint))
  (match (map-get? verification-records { hazard-id: hazard-id })
    verification-record
      (some (get average-priority verification-record))
    none
  )
)

;; Read-only function to get dispute information
(define-read-only (get-dispute-info (hazard-id uint))
  (map-get? disputed-verifications { hazard-id: hazard-id })
)

;; Read-only function to check voting status
(define-read-only (get-voting-status (hazard-id uint))
  (is-voting-open hazard-id)
)

;; title: hazard-verification-system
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

