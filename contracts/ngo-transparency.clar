;; NGO Transparency Contract
;; Enables transparent tracking of non-profit donations, expenditures, and milestones

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-NGO-EXISTS (err u101))
(define-constant ERR-NGO-NOT-FOUND (err u102))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u103))
(define-constant ERR-INVALID-AMOUNT (err u104))
(define-constant ERR-INSUFFICIENT-FUNDS (err u105))
(define-constant ERR-MILESTONE-NOT-FOUND (err u106))
(define-constant ERR-ALREADY-APPROVED (err u107))
(define-constant ERR-EXPENDITURE-NOT-FOUND (err u108))
(define-constant ERR-INVALID-STATUS (err u109))
(define-constant ERR-APPROVAL-THRESHOLD-NOT-MET (err u110))

;; Data Variables
(define-data-var ngo-count uint u0)
(define-data-var campaign-count uint u0)
(define-data-var donation-count uint u0)
(define-data-var expenditure-count uint u0)
(define-data-var milestone-count uint u0)

;; Data Maps

;; NGO Registry
(define-map ngos
  { ngo-id: uint }
  {
    name: (string-ascii 100),
    administrator: principal,
    registration-block: uint,
    active: bool,
    total-received: uint,
    total-spent: uint,
    required-approvers: uint
  }
)

;; Campaign Management
(define-map campaigns
  { campaign-id: uint }
  {
    ngo-id: uint,
    name: (string-ascii 100),
    description: (string-utf8 500),
    target-amount: uint,
    raised-amount: uint,
    spent-amount: uint,
    start-block: uint,
    end-block: uint,
    active: bool
  }
)

;; Donation Records
(define-map donations
  { donation-id: uint }
  {
    campaign-id: uint,
    donor: principal,
    amount: uint,
    timestamp: uint,
    message: (string-utf8 200)
  }
)

;; Expenditure Tracking
(define-map expenditures
  { expenditure-id: uint }
  {
    campaign-id: uint,
    amount: uint,
    category: (string-ascii 50),
    description: (string-utf8 300),
    recipient: principal,
    timestamp: uint,
    approved: bool,
    approval-count: uint,
    executed: bool
  }
)

;; Milestone Tracking
(define-map milestones
  { milestone-id: uint }
  {
    campaign-id: uint,
    description: (string-utf8 300),
    target-amount: uint,
    completion-criteria: (string-utf8 200),
    completed: bool,
    completion-block: uint,
    verified: bool
  }
)

;; Approver Authorization
(define-map approvers
  { ngo-id: uint, approver: principal }
  { authorized: bool }
)

;; Expenditure Approvals
(define-map expenditure-approvals
  { expenditure-id: uint, approver: principal }
  { approved: bool, timestamp: uint }
)

;; Helper Maps for Lookups
(define-map ngo-by-admin
  { administrator: principal }
  { ngo-id: uint }
)

;; Private Functions

(define-private (is-ngo-admin (ngo-id uint) (caller principal))
  (match (map-get? ngos { ngo-id: ngo-id })
    ngo (is-eq (get administrator ngo) caller)
    false
  )
)

(define-private (is-authorized-approver (ngo-id uint) (caller principal))
  (default-to false 
    (get authorized (map-get? approvers { ngo-id: ngo-id, approver: caller }))
  )
)

(define-private (calculate-available-funds (campaign-id uint))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign (- (get raised-amount campaign) (get spent-amount campaign))
    u0
  )
)

;; Public Functions

;; NGO Registration
(define-public (register-ngo (name (string-ascii 100)) (required-approvers uint))
  (let
    (
      (new-ngo-id (+ (var-get ngo-count) u1))
    )
    (asserts! (is-none (map-get? ngo-by-admin { administrator: tx-sender })) ERR-NGO-EXISTS)
    (map-set ngos
      { ngo-id: new-ngo-id }
      {
        name: name,
        administrator: tx-sender,
        registration-block: stacks-block-height,
        active: true,
        total-received: u0,
        total-spent: u0,
        required-approvers: required-approvers
      }
    )
    (map-set ngo-by-admin { administrator: tx-sender } { ngo-id: new-ngo-id })
    (var-set ngo-count new-ngo-id)
    (ok new-ngo-id)
  )
)

;; Add Authorized Approver
(define-public (add-approver (ngo-id uint) (approver principal))
  (begin
    (asserts! (is-ngo-admin ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    (map-set approvers
      { ngo-id: ngo-id, approver: approver }
      { authorized: true }
    )
    (ok true)
  )
)

;; Create Campaign
(define-public (create-campaign 
    (ngo-id uint)
    (name (string-ascii 100))
    (description (string-utf8 500))
    (target-amount uint)
    (duration-blocks uint)
  )
  (let
    (
      (new-campaign-id (+ (var-get campaign-count) u1))
    )
    (asserts! (is-ngo-admin ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? ngos { ngo-id: ngo-id })) ERR-NGO-NOT-FOUND)
    (map-set campaigns
      { campaign-id: new-campaign-id }
      {
        ngo-id: ngo-id,
        name: name,
        description: description,
        target-amount: target-amount,
        raised-amount: u0,
        spent-amount: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height duration-blocks),
        active: true
      }
    )
    (var-set campaign-count new-campaign-id)
    (ok new-campaign-id)
  )
)

;; Make Donation
(define-public (make-donation 
    (campaign-id uint)
    (amount uint)
    (message (string-utf8 200))
  )
  (let
    (
      (new-donation-id (+ (var-get donation-count) u1))
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
      (ngo-id (get ngo-id campaign))
      (ngo (unwrap! (map-get? ngos { ngo-id: ngo-id }) ERR-NGO-NOT-FOUND))
    )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (get active campaign) ERR-INVALID-STATUS)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Record donation
    (map-set donations
      { donation-id: new-donation-id }
      {
        campaign-id: campaign-id,
        donor: tx-sender,
        amount: amount,
        timestamp: stacks-block-height,
        message: message
      }
    )
    
    ;; Update campaign raised amount
    (map-set campaigns
      { campaign-id: campaign-id }
      (merge campaign { raised-amount: (+ (get raised-amount campaign) amount) })
    )
    
    ;; Update NGO total received
    (map-set ngos
      { ngo-id: ngo-id }
      (merge ngo { total-received: (+ (get total-received ngo) amount) })
    )
    
    (var-set donation-count new-donation-id)
    (ok new-donation-id)
  )
)

;; Create Expenditure Request
(define-public (create-expenditure
    (campaign-id uint)
    (amount uint)
    (category (string-ascii 50))
    (description (string-utf8 300))
    (recipient principal)
  )
  (let
    (
      (new-expenditure-id (+ (var-get expenditure-count) u1))
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
      (ngo-id (get ngo-id campaign))
      (available-funds (calculate-available-funds campaign-id))
    )
    (asserts! (is-ngo-admin ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount available-funds) ERR-INSUFFICIENT-FUNDS)
    
    (map-set expenditures
      { expenditure-id: new-expenditure-id }
      {
        campaign-id: campaign-id,
        amount: amount,
        category: category,
        description: description,
        recipient: recipient,
        timestamp: stacks-block-height,
        approved: false,
        approval-count: u0,
        executed: false
      }
    )
    
    (var-set expenditure-count new-expenditure-id)
    (ok new-expenditure-id)
  )
)

;; Approve Expenditure
(define-public (approve-expenditure (expenditure-id uint))
  (let
    (
      (expenditure (unwrap! (map-get? expenditures { expenditure-id: expenditure-id }) ERR-EXPENDITURE-NOT-FOUND))
      (campaign (unwrap! (map-get? campaigns { campaign-id: (get campaign-id expenditure) }) ERR-CAMPAIGN-NOT-FOUND))
      (ngo-id (get ngo-id campaign))
      (ngo (unwrap! (map-get? ngos { ngo-id: ngo-id }) ERR-NGO-NOT-FOUND))
      (already-approved (default-to false 
        (get approved (map-get? expenditure-approvals { expenditure-id: expenditure-id, approver: tx-sender }))))
    )
    (asserts! (is-authorized-approver ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not already-approved) ERR-ALREADY-APPROVED)
    (asserts! (not (get executed expenditure)) ERR-INVALID-STATUS)
    
    ;; Record approval
    (map-set expenditure-approvals
      { expenditure-id: expenditure-id, approver: tx-sender }
      { approved: true, timestamp: stacks-block-height }
    )
    
    ;; Update approval count
    (let
      (
        (new-approval-count (+ (get approval-count expenditure) u1))
        (is-fully-approved (>= new-approval-count (get required-approvers ngo)))
      )
      (map-set expenditures
        { expenditure-id: expenditure-id }
        (merge expenditure { 
          approval-count: new-approval-count,
          approved: is-fully-approved
        })
      )
      (ok is-fully-approved)
    )
  )
)

;; Execute Approved Expenditure
(define-public (execute-expenditure (expenditure-id uint))
  (let
    (
      (expenditure (unwrap! (map-get? expenditures { expenditure-id: expenditure-id }) ERR-EXPENDITURE-NOT-FOUND))
      (campaign (unwrap! (map-get? campaigns { campaign-id: (get campaign-id expenditure) }) ERR-CAMPAIGN-NOT-FOUND))
      (ngo-id (get ngo-id campaign))
      (ngo (unwrap! (map-get? ngos { ngo-id: ngo-id }) ERR-NGO-NOT-FOUND))
    )
    (asserts! (is-ngo-admin ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get approved expenditure) ERR-APPROVAL-THRESHOLD-NOT-MET)
    (asserts! (not (get executed expenditure)) ERR-INVALID-STATUS)
    
    ;; Transfer funds
    (try! (as-contract (stx-transfer? (get amount expenditure) tx-sender (get recipient expenditure))))
    
    ;; Update expenditure status
    (map-set expenditures
      { expenditure-id: expenditure-id }
      (merge expenditure { executed: true })
    )
    
    ;; Update campaign spent amount
    (map-set campaigns
      { campaign-id: (get campaign-id expenditure) }
      (merge campaign { spent-amount: (+ (get spent-amount campaign) (get amount expenditure)) })
    )
    
    ;; Update NGO total spent
    (map-set ngos
      { ngo-id: ngo-id }
      (merge ngo { total-spent: (+ (get total-spent ngo) (get amount expenditure)) })
    )
    
    (ok true)
  )
)

;; Create Milestone
(define-public (create-milestone
    (campaign-id uint)
    (description (string-utf8 300))
    (target-amount uint)
    (completion-criteria (string-utf8 200))
  )
  (let
    (
      (new-milestone-id (+ (var-get milestone-count) u1))
      (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
      (ngo-id (get ngo-id campaign))
    )
    (asserts! (is-ngo-admin ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set milestones
      { milestone-id: new-milestone-id }
      {
        campaign-id: campaign-id,
        description: description,
        target-amount: target-amount,
        completion-criteria: completion-criteria,
        completed: false,
        completion-block: u0,
        verified: false
      }
    )
    
    (var-set milestone-count new-milestone-id)
    (ok new-milestone-id)
  )
)

;; Verify Milestone Completion
(define-public (verify-milestone (milestone-id uint))
  (let
    (
      (milestone (unwrap! (map-get? milestones { milestone-id: milestone-id }) ERR-MILESTONE-NOT-FOUND))
      (campaign (unwrap! (map-get? campaigns { campaign-id: (get campaign-id milestone) }) ERR-CAMPAIGN-NOT-FOUND))
      (ngo-id (get ngo-id campaign))
    )
    (asserts! (is-authorized-approver ngo-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get verified milestone)) ERR-ALREADY-APPROVED)
    
    (map-set milestones
      { milestone-id: milestone-id }
      (merge milestone { 
        completed: true,
        completion-block: stacks-block-height,
        verified: true
      })
    )
    
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-ngo-info (ngo-id uint))
  (map-get? ngos { ngo-id: ngo-id })
)

(define-read-only (get-campaign-info (campaign-id uint))
  (map-get? campaigns { campaign-id: campaign-id })
)

(define-read-only (get-donation-info (donation-id uint))
  (map-get? donations { donation-id: donation-id })
)

(define-read-only (get-expenditure-info (expenditure-id uint))
  (map-get? expenditures { expenditure-id: expenditure-id })
)

(define-read-only (get-milestone-info (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

(define-read-only (get-campaign-balance (campaign-id uint))
  (ok (calculate-available-funds campaign-id))
)

(define-read-only (is-approver (ngo-id uint) (approver principal))
  (ok (is-authorized-approver ngo-id approver))
)

(define-read-only (get-ngo-count)
  (ok (var-get ngo-count))
)

(define-read-only (get-campaign-count)
  (ok (var-get campaign-count))
)

(define-read-only (get-donation-count)
  (ok (var-get donation-count))
)

(define-read-only (get-expenditure-count)
  (ok (var-get expenditure-count))
)

(define-read-only (get-milestone-count)
  (ok (var-get milestone-count))
)

;; title: ngo-transparency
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

