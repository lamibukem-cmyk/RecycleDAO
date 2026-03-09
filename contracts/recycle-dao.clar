;; RecycleDAO - Waste Recycling Credit DAO Smart Contract
;; Incentivizes waste recycling through token-based rewards and DAO governance

;; ==============================================
;; CONSTANTS AND ERROR CODES
;; ==============================================

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-AUTHORIZED (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-INSUFFICIENT-BALANCE (err u103))
(define-constant ERR-INVALID-MATERIAL-TYPE (err u104))
(define-constant ERR-ALREADY-VERIFIED (err u105))
(define-constant ERR-NOT-VERIFIED (err u106))
(define-constant ERR-INVALID-PROPOSAL (err u107))
(define-constant ERR-VOTING-PERIOD-ENDED (err u108))
(define-constant ERR-PROPOSAL-EXECUTED (err u109))
(define-constant ERR-INSUFFICIENT-VOTES (err u110))
(define-constant ERR-ALREADY-VOTED (err u111))
(define-constant ERR-INVALID-WEIGHT (err u112))
(define-constant ERR-RECYCLER-NOT-FOUND (err u113))
(define-constant ERR-VERIFIER-NOT-FOUND (err u114))

;; Material type constants
(define-constant MATERIAL-PLASTIC u1)
(define-constant MATERIAL-GLASS u2)
(define-constant MATERIAL-METAL u3)
(define-constant MATERIAL-PAPER u4)
(define-constant MATERIAL-ELECTRONIC u5)

;; Governance constants
(define-constant VOTING-PERIOD u1008) ;; ~1 week in blocks
(define-constant MIN-PROPOSAL-THRESHOLD u5000000) ;; 5% of initial supply
(define-constant EXECUTION-DELAY u144) ;; ~1 day in blocks

;; ==============================================
;; DATA VARIABLES
;; ==============================================

(define-data-var token-name (string-ascii 32) "RecycleCredit")
(define-data-var token-symbol (string-ascii 10) "REC")
(define-data-var token-decimals uint u6)
(define-data-var total-supply uint u0)
(define-data-var next-recycling-id uint u1)
(define-data-var next-proposal-id uint u1)

;; Material reward rates (REC per gram)
(define-data-var plastic-rate uint u10) ;; 10 REC per 1000g (1kg)
(define-data-var glass-rate uint u8)
(define-data-var metal-rate uint u15)
(define-data-var paper-rate uint u5)
(define-data-var electronic-rate uint u25000) ;; 25000 REC per unit

;; System parameters
(define-data-var min-recycling-weight uint u100) ;; 100g minimum
(define-data-var verification-reward uint u100) ;; Verifier reward
(define-data-var daily-limit-per-user uint u10000) ;; 10kg daily limit per user

;; ==============================================
;; DATA MAPS
;; ==============================================

;; Token balances
(define-map token-balances principal uint)
(define-map total-recycled principal uint)
(define-map last-recycling-block principal uint)
(define-map daily-recycling-amount principal uint)
(define-map daily-block-reset principal uint)

;; Recycling activities
(define-map recycling-activities 
  uint
  {
    recycler: principal,
    material-type: uint,
    weight: uint, ;; in grams
    proof-reference: (string-ascii 128),
    timestamp: uint,
    verifier: (optional principal),
    verified: bool,
    reward-claimed: bool,
    reward-amount: uint
  }
)

;; User recycling stats
(define-map recycler-stats
  principal
  {
    total-recycling-count: uint,
    total-weight-recycled: uint,
    total-rewards-earned: uint,
    reputation-score: uint,
    last-activity-block: uint,
    consecutive-days: uint
  }
)

;; Authorized verifiers
(define-map authorized-verifiers principal bool)

;; Governance proposals
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 256),
    description: (string-ascii 1024),
    proposal-type: uint, ;; 1=rate-change, 2=param-change, 3=verifier-change
    parameter-value: uint,
    created-at: uint,
    voting-end: uint,
    executed: bool,
    votes-for: uint,
    votes-against: uint,
    total-votes: uint
  }
)

;; Proposal votes tracking
(define-map proposal-votes {proposal-id: uint, voter: principal} bool)
(define-map voter-voted {proposal-id: uint, voter: principal} bool)

;; ==============================================
;; READ-ONLY FUNCTIONS
;; ==============================================

;; Get token info
(define-read-only (get-token-info)
  {
    name: (var-get token-name),
    symbol: (var-get token-symbol),
    decimals: (var-get token-decimals),
    total-supply: (var-get total-supply)
  }
)

;; Get token balance
(define-read-only (get-balance (user principal))
  (default-to u0 (map-get? token-balances user))
)

;; Get recycler statistics
(define-read-only (get-recycler-stats (recycler principal))
  (map-get? recycler-stats recycler)
)

;; Get recycling activity details
(define-read-only (get-recycling-activity (activity-id uint))
  (map-get? recycling-activities activity-id)
)

;; Get current material rates
(define-read-only (get-material-rates)
  {
    plastic: (var-get plastic-rate),
    glass: (var-get glass-rate),
    metal: (var-get metal-rate),
    paper: (var-get paper-rate),
    electronic: (var-get electronic-rate)
  }
)

;; Check if user is authorized verifier
(define-read-only (is-verifier (user principal))
  (default-to false (map-get? authorized-verifiers user))
)

;; Get proposal information
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Calculate recycling reward
(define-read-only (calculate-reward (material-type uint) (weight uint))
  (let
    (
      (base-rate 
        (if (is-eq material-type MATERIAL-PLASTIC) (var-get plastic-rate)
          (if (is-eq material-type MATERIAL-GLASS) (var-get glass-rate)
            (if (is-eq material-type MATERIAL-METAL) (var-get metal-rate)
              (if (is-eq material-type MATERIAL-PAPER) (var-get paper-rate)
                (if (is-eq material-type MATERIAL-ELECTRONIC) (var-get electronic-rate)
                  u0))))))
    )
    (if (is-eq material-type MATERIAL-ELECTRONIC)
      base-rate ;; Electronic items are per unit
      (/ (* base-rate weight) u1000)) ;; Other materials are per kg, convert from grams
  )
)

;; Check daily recycling limit
(define-read-only (check-daily-limit (user principal) (weight uint))
  (let
    (
      (last-reset-block (default-to u0 (map-get? daily-block-reset user)))
      (current-daily-amount (if (>= (- stacks-block-height last-reset-block) u144) ;; Reset after 1 day
                               u0
                               (default-to u0 (map-get? daily-recycling-amount user))))
    )
    (<= (+ current-daily-amount weight) (var-get daily-limit-per-user))
  )
)

;; ==============================================
;; PRIVATE FUNCTIONS
;; ==============================================

;; Mint tokens
(define-private (mint-tokens (recipient principal) (amount uint))
  (begin
    (var-set total-supply (+ (var-get total-supply) amount))
    (map-set token-balances recipient (+ (get-balance recipient) amount))
    (ok amount)
  )
)

;; Update recycler stats
(define-private (update-recycler-stats (recycler principal) (weight uint) (reward uint))
  (let
    (
      (current-stats (default-to 
        {
          total-recycling-count: u0,
          total-weight-recycled: u0,
          total-rewards-earned: u0,
          reputation-score: u0,
          last-activity-block: u0,
          consecutive-days: u0
        }
        (map-get? recycler-stats recycler)))
      (new-reputation (+ (get reputation-score current-stats) (/ weight u100))) ;; 1 rep per 100g
    )
    (map-set recycler-stats recycler
      {
        total-recycling-count: (+ (get total-recycling-count current-stats) u1),
        total-weight-recycled: (+ (get total-weight-recycled current-stats) weight),
        total-rewards-earned: (+ (get total-rewards-earned current-stats) reward),
        reputation-score: new-reputation,
        last-activity-block: stacks-block-height,
        consecutive-days: (+ (get consecutive-days current-stats) u1) ;; Simplified consecutive tracking
      }
    )
  )
)

;; Update daily recycling tracking
(define-private (update-daily-tracking (user principal) (weight uint))
  (let
    (
      (last-reset-block (default-to u0 (map-get? daily-block-reset user)))
      (should-reset (>= (- stacks-block-height last-reset-block) u144))
    )
    (if should-reset
      (begin
        (map-set daily-recycling-amount user weight)
        (map-set daily-block-reset user stacks-block-height)
      )
      (map-set daily-recycling-amount user 
        (+ (default-to u0 (map-get? daily-recycling-amount user)) weight))
    )
  )
)

;; ==============================================
;; PUBLIC FUNCTIONS - RECYCLING
;; ==============================================

;; Submit recycling activity
(define-public (submit-recycling-activity (material-type uint) (weight uint) (proof-reference (string-ascii 128)))
  (let
    (
      (recycling-id (var-get next-recycling-id))
      (reward-amount (calculate-reward material-type weight))
    )
    (asserts! (and (>= material-type u1) (<= material-type u5)) ERR-INVALID-MATERIAL-TYPE)
    (asserts! (>= weight (var-get min-recycling-weight)) ERR-INVALID-WEIGHT)
    (asserts! (check-daily-limit tx-sender weight) ERR-INVALID-AMOUNT)
    
    ;; Create recycling activity record
    (map-set recycling-activities recycling-id
      {
        recycler: tx-sender,
        material-type: material-type,
        weight: weight,
        proof-reference: proof-reference,
        timestamp: stacks-block-height,
        verifier: none,
        verified: false,
        reward-claimed: false,
        reward-amount: reward-amount
      }
    )
    
    ;; Update tracking
    (update-daily-tracking tx-sender weight)
    (var-set next-recycling-id (+ recycling-id u1))
    
    ;; Update total recycled for user
    (map-set total-recycled tx-sender 
      (+ (default-to u0 (map-get? total-recycled tx-sender)) weight))
    
    (ok recycling-id)
  )
)

;; Verify recycling activity (verifiers only)
(define-public (verify-recycling (activity-id uint))
  (let
    (
      (activity (unwrap! (map-get? recycling-activities activity-id) ERR-INVALID-PROPOSAL))
    )
    (asserts! (is-verifier tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get verified activity)) ERR-ALREADY-VERIFIED)
    
    ;; Update activity as verified
    (map-set recycling-activities activity-id
      (merge activity { verifier: (some tx-sender), verified: true }))
    
    ;; Award verifier reward
    (unwrap! (mint-tokens tx-sender (var-get verification-reward)) ERR-INVALID-AMOUNT)
    
    (ok true)
  )
)

;; Claim recycling rewards
(define-public (claim-rewards (activity-id uint))
  (let
    (
      (activity (unwrap! (map-get? recycling-activities activity-id) ERR-INVALID-PROPOSAL))
      (recycler (get recycler activity))
      (reward-amount (get reward-amount activity))
    )
    (asserts! (is-eq tx-sender recycler) ERR-NOT-AUTHORIZED)
    (asserts! (get verified activity) ERR-NOT-VERIFIED)
    (asserts! (not (get reward-claimed activity)) ERR-ALREADY-VERIFIED)
    
    ;; Mint reward tokens
    (unwrap! (mint-tokens recycler reward-amount) ERR-INVALID-AMOUNT)
    
    ;; Update activity as reward claimed
    (map-set recycling-activities activity-id
      (merge activity { reward-claimed: true }))
    
    ;; Update recycler stats
    (update-recycler-stats recycler (get weight activity) reward-amount)
    
    (ok reward-amount)
  )
)

;; ==============================================
;; PUBLIC FUNCTIONS - GOVERNANCE
;; ==============================================

;; Create governance proposal
(define-public (create-proposal 
    (title (string-ascii 256))
    (description (string-ascii 1024))
    (proposal-type uint)
    (parameter-value uint))
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (proposer-balance (get-balance tx-sender))
    )
    (asserts! (>= proposer-balance MIN-PROPOSAL-THRESHOLD) ERR-INSUFFICIENT-BALANCE)
    (asserts! (and (>= proposal-type u1) (<= proposal-type u3)) ERR-INVALID-PROPOSAL)
    
    ;; Create proposal
    (map-set proposals proposal-id
      {
        proposer: tx-sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        parameter-value: parameter-value,
        created-at: stacks-block-height,
        voting-end: (+ stacks-block-height VOTING-PERIOD),
        executed: false,
        votes-for: u0,
        votes-against: u0,
        total-votes: u0
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-INVALID-PROPOSAL))
      (voter-balance (get-balance tx-sender))
      (vote-key {proposal-id: proposal-id, voter: tx-sender})
    )
    (asserts! (<= stacks-block-height (get voting-end proposal)) ERR-VOTING-PERIOD-ENDED)
    (asserts! (is-none (map-get? voter-voted vote-key)) ERR-ALREADY-VOTED)
    (asserts! (> voter-balance u0) ERR-INSUFFICIENT-BALANCE)
    
    ;; Record vote
    (map-set proposal-votes vote-key vote-for)
    (map-set voter-voted vote-key true)
    
    ;; Update proposal vote counts
    (map-set proposals proposal-id
      (merge proposal
        {
          votes-for: (if vote-for 
                       (+ (get votes-for proposal) voter-balance)
                       (get votes-for proposal)),
          votes-against: (if vote-for 
                           (get votes-against proposal)
                           (+ (get votes-against proposal) voter-balance)),
          total-votes: (+ (get total-votes proposal) voter-balance)
        }
      ))
    
    (ok true)
  )
)

;; Execute proposal
(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) ERR-INVALID-PROPOSAL))
      (votes-for (get votes-for proposal))
      (votes-against (get votes-against proposal))
      (total-votes (get total-votes proposal))
    )
    (asserts! (> stacks-block-height (+ (get voting-end proposal) EXECUTION-DELAY)) ERR-VOTING-PERIOD-ENDED)
    (asserts! (not (get executed proposal)) ERR-PROPOSAL-EXECUTED)
    (asserts! (> votes-for votes-against) ERR-INSUFFICIENT-VOTES)
    (asserts! (> total-votes MIN-PROPOSAL-THRESHOLD) ERR-INSUFFICIENT-VOTES)
    
    ;; Execute based on proposal type
    (begin
      (if (is-eq (get proposal-type proposal) u1) ;; Material rate change
          (var-set plastic-rate (get parameter-value proposal))
          (if (is-eq (get proposal-type proposal) u2) ;; System parameter change
              (var-set min-recycling-weight (get parameter-value proposal))
              true ;; Other proposal types
          ))
      
      ;; Mark as executed
      (map-set proposals proposal-id
        (merge proposal { executed: true }))
      
      (ok true)
    )
  )
)

;; ==============================================
;; PUBLIC FUNCTIONS - ADMINISTRATION
;; ==============================================

;; Add authorized verifier (owner only)
(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set authorized-verifiers verifier true)
    (ok true)
  )
)

;; Remove verifier (owner only)
(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-delete authorized-verifiers verifier)
    (ok true)
  )
)

;; Update material rates (owner only - emergency use)
(define-public (set-material-rate (material-type uint) (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (and (>= material-type u1) (<= material-type u5)) ERR-INVALID-MATERIAL-TYPE)
    
    (begin
      (if (is-eq material-type MATERIAL-PLASTIC) (var-set plastic-rate new-rate)
        (if (is-eq material-type MATERIAL-GLASS) (var-set glass-rate new-rate)
          (if (is-eq material-type MATERIAL-METAL) (var-set metal-rate new-rate)
            (if (is-eq material-type MATERIAL-PAPER) (var-set paper-rate new-rate)
              (if (is-eq material-type MATERIAL-ELECTRONIC) (var-set electronic-rate new-rate)
                true)))))
      
      (ok true)
    )
  )
)

;; ==============================================
;; INITIALIZATION
;; ==============================================

;; Initialize contract with owner as first verifier
(begin
  (map-set authorized-verifiers CONTRACT-OWNER true)
)

