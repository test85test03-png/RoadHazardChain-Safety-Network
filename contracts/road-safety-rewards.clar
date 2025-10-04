;; Road Safety Rewards Contract
;; Token rewards for reporting road hazards and municipal crews responding quickly to repairs

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-INSUFFICIENT-BALANCE (err u402))
(define-constant ERR-REWARD-ALREADY-CLAIMED (err u409))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-TOKEN-NOT-FOUND (err u404))

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Token name and symbol
(define-constant TOKEN-NAME "Road Safety Token")
(define-constant TOKEN-SYMBOL "RST")
(define-constant TOKEN-DECIMALS u6)

;; Reward amounts (in micro-tokens)
(define-constant REPORT-REWARD u10000000)      ;; 10 RST for hazard report
(define-constant VERIFICATION-REWARD u5000000) ;; 5 RST for verification
(define-constant COMPLETION-REWARD u50000000)  ;; 50 RST for completion
(define-constant BONUS-MULTIPLIER u2)          ;; 2x for fast completion

;; Token supply and balances
(define-data-var total-supply uint u0)
(define-data-var max-supply uint u1000000000000) ;; 1 million RST

;; Balances map
(define-map token-balances
  { account: principal }
  { balance: uint }
)

;; Reward claims tracking
(define-map reward-claims
  { hazard-id: uint, claim-type: uint, claimant: principal }
  {
    amount: uint,
    claimed-at: uint,
    verified: bool
  }
)

;; Reward types
(define-constant REWARD-TYPE-REPORT u1)
(define-constant REWARD-TYPE-VERIFICATION u2)
(define-constant REWARD-TYPE-COMPLETION u3)
(define-constant REWARD-TYPE-BONUS u4)

;; Admin functions
(define-data-var admin-list (list 10 principal) (list CONTRACT-OWNER))

;; Helper function to check admin status
(define-private (is-admin (user principal))
  (is-some (index-of (var-get admin-list) user))
)

;; Helper function to get balance
(define-private (get-balance-or-zero (account principal))
  (default-to u0 (get balance (map-get? token-balances { account: account })))
)

;; Helper function to mint tokens
(define-private (mint-tokens (recipient principal) (amount uint))
  (let 
    (
      (current-balance (get-balance-or-zero recipient))
      (current-supply (var-get total-supply))
    )
    ;; Check if minting would exceed max supply
    (asserts! (<= (+ current-supply amount) (var-get max-supply)) ERR-INSUFFICIENT-BALANCE)
    
    ;; Update recipient balance
    (map-set token-balances
      { account: recipient }
      { balance: (+ current-balance amount) }
    )
    
    ;; Update total supply
    (var-set total-supply (+ current-supply amount))
    
    (ok amount)
  )
)

;; Helper function to transfer tokens
(define-private (transfer-tokens (sender principal) (recipient principal) (amount uint))
  (let 
    (
      (sender-balance (get-balance-or-zero sender))
      (recipient-balance (get-balance-or-zero recipient))
    )
    ;; Check if sender has sufficient balance
    (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Update balances
    (map-set token-balances
      { account: sender }
      { balance: (- sender-balance amount) }
    )
    
    (map-set token-balances
      { account: recipient }
      { balance: (+ recipient-balance amount) }
    )
    
    (ok amount)
  )
)

;; Public function to claim report reward
(define-public (claim-report-reward (hazard-id uint))
  (let 
    (
      (claimant tx-sender)
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (claim-key { hazard-id: hazard-id, claim-type: REWARD-TYPE-REPORT, claimant: claimant })
    )
    ;; Check if reward hasn't been claimed already
    (asserts! (is-none (map-get? reward-claims claim-key)) ERR-REWARD-ALREADY-CLAIMED)
    
    ;; Record the claim
    (map-set reward-claims
      claim-key
      {
        amount: REPORT-REWARD,
        claimed-at: current-time,
        verified: false
      }
    )
    
    ;; Mint tokens to claimant
    (try! (mint-tokens claimant REPORT-REWARD))
    
    (ok REPORT-REWARD)
  )
)

;; Public function to claim verification reward
(define-public (claim-verification-reward (hazard-id uint))
  (let 
    (
      (claimant tx-sender)
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (claim-key { hazard-id: hazard-id, claim-type: REWARD-TYPE-VERIFICATION, claimant: claimant })
    )
    ;; Check if reward hasn't been claimed already
    (asserts! (is-none (map-get? reward-claims claim-key)) ERR-REWARD-ALREADY-CLAIMED)
    
    ;; Record the claim
    (map-set reward-claims
      claim-key
      {
        amount: VERIFICATION-REWARD,
        claimed-at: current-time,
        verified: false
      }
    )
    
    ;; Mint tokens to claimant
    (try! (mint-tokens claimant VERIFICATION-REWARD))
    
    (ok VERIFICATION-REWARD)
  )
)

;; Public function to claim completion reward (for maintenance crews)
(define-public (claim-completion-reward (hazard-id uint) (completion-time-hours uint))
  (let 
    (
      (claimant tx-sender)
      (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
      (claim-key { hazard-id: hazard-id, claim-type: REWARD-TYPE-COMPLETION, claimant: claimant })
      (base-reward COMPLETION-REWARD)
      ;; Bonus for completing within 24 hours
      (fast-completion-bonus (if (<= completion-time-hours u24) (* base-reward BONUS-MULTIPLIER) u0))
      (total-reward (+ base-reward fast-completion-bonus))
    )
    ;; Check if reward hasn't been claimed already
    (asserts! (is-none (map-get? reward-claims claim-key)) ERR-REWARD-ALREADY-CLAIMED)
    
    ;; Record the claim
    (map-set reward-claims
      claim-key
      {
        amount: total-reward,
        claimed-at: current-time,
        verified: false
      }
    )
    
    ;; Mint tokens to claimant
    (try! (mint-tokens claimant total-reward))
    
    ;; Record bonus claim if applicable
    (if (> fast-completion-bonus u0)
      (map-set reward-claims
        { hazard-id: hazard-id, claim-type: REWARD-TYPE-BONUS, claimant: claimant }
        {
          amount: fast-completion-bonus,
          claimed-at: current-time,
          verified: false
        }
      )
      true
    )
    
    (ok total-reward)
  )
)

;; Public function to verify reward claim (admin only)
(define-public (verify-reward-claim 
  (hazard-id uint) 
  (claim-type uint) 
  (claimant principal)
)
  (let 
    (
      (claim-key { hazard-id: hazard-id, claim-type: claim-type, claimant: claimant })
      (claim-record (unwrap! (map-get? reward-claims claim-key) ERR-TOKEN-NOT-FOUND))
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Update claim as verified
    (map-set reward-claims
      claim-key
      (merge claim-record { verified: true })
    )
    
    (ok true)
  )
)

;; Public function to transfer tokens between users
(define-public (transfer (recipient principal) (amount uint))
  (let 
    (
      (sender tx-sender)
    )
    ;; Validate amount
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer tokens
    (try! (transfer-tokens sender recipient amount))
    
    (ok amount)
  )
)

;; Public function to burn tokens (reduce supply)
(define-public (burn (amount uint))
  (let 
    (
      (burner tx-sender)
      (current-balance (get-balance-or-zero burner))
      (current-supply (var-get total-supply))
    )
    ;; Check if burner has sufficient balance
    (asserts! (>= current-balance amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Validate amount
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Update burner balance
    (map-set token-balances
      { account: burner }
      { balance: (- current-balance amount) }
    )
    
    ;; Update total supply
    (var-set total-supply (- current-supply amount))
    
    (ok amount)
  )
)

;; Admin function to mint tokens directly
(define-public (admin-mint (recipient principal) (amount uint))
  (begin
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Validate amount
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Mint tokens
    (try! (mint-tokens recipient amount))
    
    (ok amount)
  )
)

;; Admin function to add new admin
(define-public (add-admin (new-admin principal))
  (let 
    (
      (current-admins (var-get admin-list))
    )
    ;; Check admin authorization
    (asserts! (is-admin tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Add new admin
    (var-set admin-list (unwrap-panic (as-max-len? (append current-admins new-admin) u10)))
    
    (ok true)
  )
)

;; Read-only function to get token balance
(define-read-only (get-balance (account principal))
  (get-balance-or-zero account)
)

;; Read-only function to get total supply
(define-read-only (get-total-supply)
  (var-get total-supply)
)

;; Read-only function to get max supply
(define-read-only (get-max-supply)
  (var-get max-supply)
)

;; Read-only function to get token info
(define-read-only (get-token-info)
  {
    name: TOKEN-NAME,
    symbol: TOKEN-SYMBOL,
    decimals: TOKEN-DECIMALS,
    total-supply: (var-get total-supply),
    max-supply: (var-get max-supply)
  }
)

;; Read-only function to get reward claim details
(define-read-only (get-reward-claim 
  (hazard-id uint) 
  (claim-type uint) 
  (claimant principal)
)
  (map-get? reward-claims { hazard-id: hazard-id, claim-type: claim-type, claimant: claimant })
)

;; Read-only function to check if reward has been claimed
(define-read-only (is-reward-claimed 
  (hazard-id uint) 
  (claim-type uint) 
  (claimant principal)
)
  (is-some (map-get? reward-claims { hazard-id: hazard-id, claim-type: claim-type, claimant: claimant }))
)

;; Read-only function to get admin list
(define-read-only (get-admin-list)
  (var-get admin-list)
)

;; Read-only function to check admin status
(define-read-only (check-admin-status (user principal))
  (is-admin user)
)

;; title: road-safety-rewards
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

