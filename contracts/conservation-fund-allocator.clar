;; Conservation Fund Allocator Contract
;; Transparent allocation of funds based on conservation milestones with escrow management

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_PROJECT_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_FUNDS (err u202))
(define-constant ERR_INVALID_MILESTONE (err u203))
(define-constant ERR_ALREADY_EXISTS (err u204))
(define-constant ERR_INVALID_DATA (err u205))
(define-constant ERR_PROJECT_NOT_ACTIVE (err u206))
(define-constant ERR_MILESTONE_NOT_READY (err u207))
(define-constant ERR_ALREADY_COMPLETED (err u208))
(define-constant ERR_FUNDING_EXPIRED (err u209))
(define-constant ERR_VERIFICATION_REQUIRED (err u210))

;; Platform constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant PLATFORM_FEE u250) ;; 2.5%
(define-constant MIN_FUNDING_AMOUNT u1000000) ;; 1 STX minimum
(define-constant MAX_MILESTONES u10)
(define-constant VERIFICATION_PERIOD u1008) ;; 7 days in blocks
(define-constant FUNDING_TIMEOUT u8640) ;; 60 days in blocks

;; Conservation project registry
(define-map conservation-projects
    { project-id: (string-ascii 64) }
    {
        title: (string-ascii 200),
        description: (string-ascii 1000),
        organization: (string-ascii 100),
        project-lead: principal,
        target-species: (string-ascii 100),
        location: (string-ascii 200),
        funding-goal: uint,
        current-funding: uint,
        creation-date: uint,
        funding-deadline: uint,
        is-active: bool,
        is-completed: bool,
        total-milestones: uint,
        completed-milestones: uint,
        verification-score: uint,
        impact-category: (string-ascii 50)
    }
)

;; Project milestones
(define-map project-milestones
    { project-id: (string-ascii 64), milestone-id: uint }
    {
        title: (string-ascii 200),
        description: (string-ascii 500),
        funding-amount: uint,
        completion-criteria: (string-ascii 300),
        target-date: uint,
        is-completed: bool,
        completion-date: uint,
        verification-status: (string-ascii 20),
        evidence-hash: (optional (buff 32)),
        verifier: (optional principal),
        verification-date: uint
    }
)

;; Funding contributions
(define-map funding-contributions
    { project-id: (string-ascii 64), contributor: principal, contribution-id: uint }
    {
        amount: uint,
        contribution-date: uint,
        milestone-target: uint,
        refund-requested: bool,
        refund-processed: bool,
        reward-tokens: uint,
        supporter-message: (optional (string-ascii 200))
    }
)

;; Project escrow accounts
(define-map project-escrow
    { project-id: (string-ascii 64) }
    {
        total-held: uint,
        total-released: uint,
        milestone-allocations: (list 10 uint),
        release-schedule: (list 10 uint),
        emergency-reserve: uint,
        last-release: uint
    }
)

;; Milestone verifications
(define-map milestone-verifications
    { verification-id: uint }
    {
        project-id: (string-ascii 64),
        milestone-id: uint,
        verifier: principal,
        verification-type: (string-ascii 30),
        evidence-provided: (string-ascii 500),
        verification-result: (string-ascii 20),
        verification-date: uint,
        confidence-score: uint,
        additional-notes: (optional (string-ascii 300))
    }
)

;; Donor impact tracking
(define-map donor-profiles
    { donor: principal }
    {
        total-contributed: uint,
        projects-supported: uint,
        impact-points: uint,
        favorite-species: (string-ascii 100),
        join-date: uint,
        reputation-score: uint,
        preferences: {
            anonymous-donations: bool,
            newsletter: bool,
            impact-updates: bool
        }
    }
)

;; Emergency fund management
(define-map emergency-responses
    { emergency-id: uint }
    {
        project-id: (string-ascii 64),
        emergency-type: (string-ascii 50),
        description: (string-ascii 400),
        requested-amount: uint,
        approved-amount: uint,
        requester: principal,
        approver: (optional principal),
        request-date: uint,
        approval-date: uint,
        status: (string-ascii 20)
    }
)

;; Conservation impact metrics
(define-map impact-metrics
    { project-id: (string-ascii 64), metric-id: uint }
    {
        metric-type: (string-ascii 50),
        baseline-value: uint,
        current-value: uint,
        target-value: uint,
        measurement-date: uint,
        measurement-method: (string-ascii 100),
        verified: bool,
        impact-score: uint
    }
)

;; Platform state variables
(define-data-var next-contribution-id uint u1)
(define-data-var next-verification-id uint u1)
(define-data-var next-emergency-id uint u1)
(define-data-var total-projects uint u0)
(define-data-var total-funding-raised uint u0)
(define-data-var platform-treasury uint u0)
(define-data-var emergency-fund uint u0)

;; Private utility functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE) u10000)
)

(define-private (is-funding-deadline-valid (deadline uint))
    (and 
        (> deadline stacks-block-height)
        (<= deadline (+ stacks-block-height FUNDING_TIMEOUT))
    )
)

(define-private (calculate-milestone-progress (project-id (string-ascii 64)))
    (match (map-get? conservation-projects {project-id: project-id})
        project-data
            (let (
                (completed (get completed-milestones project-data))
                (total (get total-milestones project-data))
            )
                (if (> total u0)
                    (/ (* completed u100) total)
                    u0
                )
            )
        u0
    )
)

(define-private (validate-milestone-completion (project-id (string-ascii 64)) (milestone-id uint))
    (and 
        (is-some (map-get? conservation-projects {project-id: project-id}))
        (is-some (map-get? project-milestones {project-id: project-id, milestone-id: milestone-id}))
        (not (get is-completed (unwrap-panic (map-get? project-milestones {project-id: project-id, milestone-id: milestone-id}))))
    )
)

(define-private (release-milestone-funds (project-id (string-ascii 64)) (milestone-id uint))
    (let (
        (milestone-data (unwrap-panic (map-get? project-milestones {project-id: project-id, milestone-id: milestone-id})))
        (escrow-data (unwrap-panic (map-get? project-escrow {project-id: project-id})))
        (release-amount (get funding-amount milestone-data))
        (platform-fee (calculate-platform-fee release-amount))
        (net-amount (- release-amount platform-fee))
    )
        ;; Update escrow
        (map-set project-escrow
            {project-id: project-id}
            (merge escrow-data {
                total-released: (+ (get total-released escrow-data) release-amount),
                last-release: stacks-block-height
            })
        )
        
        ;; Update platform treasury
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        
        net-amount
    )
)

;; Public functions for project creation
(define-public (create-conservation-project (project-id (string-ascii 64)) (title (string-ascii 200)) (description (string-ascii 1000)) (organization (string-ascii 100)) (target-species (string-ascii 100)) (location (string-ascii 200)) (funding-goal uint) (funding-deadline uint) (impact-category (string-ascii 50)))
    (let (
        (existing-project (map-get? conservation-projects {project-id: project-id}))
    )
        (asserts! (is-none existing-project) ERR_ALREADY_EXISTS)
        (asserts! (>= funding-goal MIN_FUNDING_AMOUNT) ERR_INSUFFICIENT_FUNDS)
        (asserts! (is-funding-deadline-valid funding-deadline) ERR_INVALID_DATA)
        
        (map-set conservation-projects
            {project-id: project-id}
            {
                title: title,
                description: description,
                organization: organization,
                project-lead: tx-sender,
                target-species: target-species,
                location: location,
                funding-goal: funding-goal,
                current-funding: u0,
                creation-date: stacks-block-height,
                funding-deadline: funding-deadline,
                is-active: true,
                is-completed: false,
                total-milestones: u0,
                completed-milestones: u0,
                verification-score: u100,
                impact-category: impact-category
            }
        )
        
        ;; Initialize escrow
        (map-set project-escrow
            {project-id: project-id}
            {
                total-held: u0,
                total-released: u0,
                milestone-allocations: (list),
                release-schedule: (list),
                emergency-reserve: u0,
                last-release: u0
            }
        )
        
        (var-set total-projects (+ (var-get total-projects) u1))
        (ok project-id)
    )
)

;; Add milestone to project
(define-public (add-milestone (project-id (string-ascii 64)) (milestone-id uint) (title (string-ascii 200)) (description (string-ascii 500)) (funding-amount uint) (completion-criteria (string-ascii 300)) (target-date uint))
    (let (
        (project-data (unwrap! (map-get? conservation-projects {project-id: project-id}) ERR_PROJECT_NOT_FOUND))
        (existing-milestone (map-get? project-milestones {project-id: project-id, milestone-id: milestone-id}))
    )
        (asserts! (is-eq tx-sender (get project-lead project-data)) ERR_NOT_AUTHORIZED)
        (asserts! (is-none existing-milestone) ERR_ALREADY_EXISTS)
        (asserts! (< (get total-milestones project-data) MAX_MILESTONES) ERR_INVALID_MILESTONE)
        (asserts! (> target-date stacks-block-height) ERR_INVALID_DATA)
        
        (map-set project-milestones
            {project-id: project-id, milestone-id: milestone-id}
            {
                title: title,
                description: description,
                funding-amount: funding-amount,
                completion-criteria: completion-criteria,
                target-date: target-date,
                is-completed: false,
                completion-date: u0,
                verification-status: "pending",
                evidence-hash: none,
                verifier: none,
                verification-date: u0
            }
        )
        
        ;; Update project milestone count
        (map-set conservation-projects
            {project-id: project-id}
            (merge project-data {
                total-milestones: (+ (get total-milestones project-data) u1)
            })
        )
        
        (ok milestone-id)
    )
)

;; Fund conservation project
(define-public (contribute-to-project (project-id (string-ascii 64)) (amount uint) (milestone-target uint) (supporter-message (optional (string-ascii 200))))
    (let (
        (project-data (unwrap! (map-get? conservation-projects {project-id: project-id}) ERR_PROJECT_NOT_FOUND))
        (contribution-id (var-get next-contribution-id))
        (platform-fee (calculate-platform-fee amount))
        (net-contribution (- amount platform-fee))
        (existing-donor (map-get? donor-profiles {donor: tx-sender}))
    )
        (asserts! (get is-active project-data) ERR_PROJECT_NOT_ACTIVE)
        (asserts! (< stacks-block-height (get funding-deadline project-data)) ERR_FUNDING_EXPIRED)
        (asserts! (>= amount MIN_FUNDING_AMOUNT) ERR_INSUFFICIENT_FUNDS)
        
        ;; Record contribution
        (map-set funding-contributions
            {project-id: project-id, contributor: tx-sender, contribution-id: contribution-id}
            {
                amount: amount,
                contribution-date: stacks-block-height,
                milestone-target: milestone-target,
                refund-requested: false,
                refund-processed: false,
                reward-tokens: (/ amount u100), ;; 1% in reward tokens
                supporter-message: supporter-message
            }
        )
        
        ;; Update project funding
        (map-set conservation-projects
            {project-id: project-id}
            (merge project-data {
                current-funding: (+ (get current-funding project-data) net-contribution)
            })
        )
        
        ;; Update escrow
        (let (
            (escrow-data (unwrap-panic (map-get? project-escrow {project-id: project-id})))
        )
            (map-set project-escrow
                {project-id: project-id}
                (merge escrow-data {
                    total-held: (+ (get total-held escrow-data) net-contribution)
                })
            )
        )
        
        ;; Update donor profile
        (match existing-donor
            donor-data
                (map-set donor-profiles
                    {donor: tx-sender}
                    (merge donor-data {
                        total-contributed: (+ (get total-contributed donor-data) amount),
                        projects-supported: (+ (get projects-supported donor-data) u1),
                        impact-points: (+ (get impact-points donor-data) (/ amount u1000))
                    })
                )
            ;; Create new donor profile
            (map-set donor-profiles
                {donor: tx-sender}
                {
                    total-contributed: amount,
                    projects-supported: u1,
                    impact-points: (/ amount u1000),
                    favorite-species: (get target-species project-data),
                    join-date: stacks-block-height,
                    reputation-score: u100,
                    preferences: {
                        anonymous-donations: false,
                        newsletter: true,
                        impact-updates: true
                    }
                }
            )
        )
        
        ;; Update platform stats
        (var-set next-contribution-id (+ contribution-id u1))
        (var-set total-funding-raised (+ (var-get total-funding-raised) amount))
        (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
        
        (ok contribution-id)
    )
)

;; Complete milestone with verification
(define-public (complete-milestone (project-id (string-ascii 64)) (milestone-id uint) (evidence-hash (buff 32)) (completion-notes (string-ascii 300)))
    (let (
        (project-data (unwrap! (map-get? conservation-projects {project-id: project-id}) ERR_PROJECT_NOT_FOUND))
        (milestone-data (unwrap! (map-get? project-milestones {project-id: project-id, milestone-id: milestone-id}) ERR_INVALID_MILESTONE))
        (verification-id (var-get next-verification-id))
    )
        (asserts! (is-eq tx-sender (get project-lead project-data)) ERR_NOT_AUTHORIZED)
        (asserts! (not (get is-completed milestone-data)) ERR_ALREADY_COMPLETED)
        (asserts! (validate-milestone-completion project-id milestone-id) ERR_MILESTONE_NOT_READY)
        
        ;; Update milestone status
        (map-set project-milestones
            {project-id: project-id, milestone-id: milestone-id}
            (merge milestone-data {
                is-completed: true,
                completion-date: stacks-block-height,
                verification-status: "completed",
                evidence-hash: (some evidence-hash)
            })
        )
        
        ;; Create verification record
        (map-set milestone-verifications
            {verification-id: verification-id}
            {
                project-id: project-id,
                milestone-id: milestone-id,
                verifier: tx-sender,
                verification-type: "self-report",
                evidence-provided: completion-notes,
                verification-result: "verified",
                verification-date: stacks-block-height,
                confidence-score: u80,
                additional-notes: none
            }
        )
        
        ;; Update project completion count
        (map-set conservation-projects
            {project-id: project-id}
            (merge project-data {
                completed-milestones: (+ (get completed-milestones project-data) u1)
            })
        )
        
        ;; Release milestone funds
        (let (
            (released-amount (release-milestone-funds project-id milestone-id))
        )
            (var-set next-verification-id (+ verification-id u1))
            (ok released-amount)
        )
    )
)

;; Emergency fund request
(define-public (request-emergency-funds (project-id (string-ascii 64)) (emergency-type (string-ascii 50)) (description (string-ascii 400)) (requested-amount uint))
    (let (
        (project-data (unwrap! (map-get? conservation-projects {project-id: project-id}) ERR_PROJECT_NOT_FOUND))
        (emergency-id (var-get next-emergency-id))
    )
        (asserts! (is-eq tx-sender (get project-lead project-data)) ERR_NOT_AUTHORIZED)
        (asserts! (get is-active project-data) ERR_PROJECT_NOT_ACTIVE)
        (asserts! (>= (var-get emergency-fund) requested-amount) ERR_INSUFFICIENT_FUNDS)
        
        (map-set emergency-responses
            {emergency-id: emergency-id}
            {
                project-id: project-id,
                emergency-type: emergency-type,
                description: description,
                requested-amount: requested-amount,
                approved-amount: u0,
                requester: tx-sender,
                approver: none,
                request-date: stacks-block-height,
                approval-date: u0,
                status: "pending"
            }
        )
        
        (var-set next-emergency-id (+ emergency-id u1))
        (ok emergency-id)
    )
)

;; Read-only functions for data retrieval
(define-read-only (get-project-info (project-id (string-ascii 64)))
    (map-get? conservation-projects {project-id: project-id})
)

(define-read-only (get-milestone-info (project-id (string-ascii 64)) (milestone-id uint))
    (map-get? project-milestones {project-id: project-id, milestone-id: milestone-id})
)

(define-read-only (get-contribution-info (project-id (string-ascii 64)) (contributor principal) (contribution-id uint))
    (map-get? funding-contributions {project-id: project-id, contributor: contributor, contribution-id: contribution-id})
)

(define-read-only (get-donor-profile (donor principal))
    (map-get? donor-profiles {donor: donor})
)

(define-read-only (get-platform-stats)
    {
        total-projects: (var-get total-projects),
        total-funding-raised: (var-get total-funding-raised),
        platform-treasury: (var-get platform-treasury),
        emergency-fund: (var-get emergency-fund)
    }
)

(define-read-only (get-project-progress (project-id (string-ascii 64)))
    (calculate-milestone-progress project-id)
)

