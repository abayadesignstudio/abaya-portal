// Standard form: Abaya Design Studio Owner–Architect Agreement.
// Clause text uses {Fill point} tokens; scope lines use [meetings] / [revisions].

/** id is the clause's permanent key (edits, omissions and page breaks are saved against it);
 *  num, when set, is the number printed instead, so a clause can be inserted without renumbering saved data. */
export type Clause = { id: string; num?: string; title: string; std: string; kind: string; sub: boolean }
export type Section = { n: number; title: string; initial?: boolean; clauses: Clause[] }
/** name: heading override (blank = standard name); note: paragraphs printed under the phase's table; num: number after "2.11." (blank = automatic) */
export type PhaseDoc = { on: boolean; meet: number | string; rev: number | string; scope: string; deliv: string; name?: string; note?: string; num?: string }
/** A phase written for this agreement only (e.g. Zoning, Design Review & Site Approvals). Text only: its fee is carried by a standard phase in the fee by phase.
 *  after: the standard phase code it follows ('' = first). */
export type ExtraPhase = PhaseDoc & { id: string; ab: string; after: string }
/** phases: the phase codes this payment covers (grouping only; the phase fees come from DocState.split) */
export type Payment = { label: string; due: string; phase: string; pct: string; phases?: string[] }
export type Custom = { sec: string; secTitle?: string; title: string; body: string }
/** The Architect's legal name. Stored in each agreement's doc, so signed agreements keep the name they were signed under. */
export const FIRM_LEGAL_NAME = 'Abaya Design & Studio, LLC'
export const FIRM_NAME_BEFORE_2026_12 = 'Abaya Design Studio, LLC.'

export type DocState = {
  v: Record<string, string>
  ph: Record<string, PhaseDoc>
  pay: Payment[]
  /** fee by phase (% of the total fee per phase code). Sets the project's phase fees; the payment schedule only groups them for billing. */
  split?: Record<string, string>
  /** where the fee came from: a saved calculation (fee triangulator). detached = the user disconnected it; the calculator won't overwrite the fee without asking. */
  source?: { estimateId?: string; name: string; fee: number } | null
  detached?: boolean
  ex: { t: string; on: boolean }[]
  off: Record<string, boolean>
  edits: Record<string, string>
  /** manual page breaks: "s<section>" or "c<clause id>" */
  pb?: string[]
  custom: Custom[]
  /** custom phases in 2.11 (text only) */
  xph?: ExtraPhase[]
  /** 'hide': unticked phases are left out of 2.11 and its numbering (default: printed as "Intentionally omitted") */
  phOff?: 'hide'
  /** 2.11 phase order by row key (standard code or "x:<id>"), set by dragging; phases not listed keep their default place */
  phOrder?: string[]
  /** 2: line breaks and blank lines print as typed (set on every edit from Dec 8, 2026; older signed agreements keep their layout) */
  br?: number
  /** the total is fixed: Budget changes re-share it instead of changing it (database 0075) */
  lockTotal?: boolean
  /** consultant fees included in the total fee (e.g. MEP, Structural). show: itemize them under 6.2; otherwise they're lumped into the total. */
  /** abbreviations key printed under the table of contents */
  abbr?: { k: string; v: string }[]
  /** abbreviations key layout: 1 or 2 columns (default: two once the key has more than 8 entries) */
  abbrCols?: 1 | 2
  cfee?: {
    items: { label: string; amount: string; id?: string; theirs?: string; markup?: string }[]
    show: boolean
    /** linked: items mirror the project's Budget consultants (client pays = their fee + markup); arch = the architecture fee, so total = arch + consultants */
    linked?: boolean; arch?: string
  }
  /** clause headings changed for this agreement, by clause id */
  titles?: Record<string, string>
  /** 'standard' (default): general clauses use the firm's standard wording and can't be edited or omitted here.
   *  'custom': every clause is editable (e.g. a consulting / plan-review agreement). */
  terms?: 'standard' | 'custom'
  /** standard clauses unlocked (by an admin) for this agreement only, so they can be edited or omitted */
  unlocked?: string[]
  /** how changes to the standard text appear: none (default, clean text), 'text' (underline/strike + report), 'report' (report at the end only) */
  marks?: 'text' | 'report'
}

export const PHN: [string, string][] = [['CE', 'Conceptual / Exploratory'], ['SD', 'Schematic Design'], ['DD', 'Design Development'], ['CD', 'Construction Documents'], ['BN', 'Bidding & Negotiation'], ['PM', 'Permitting'], ['CA', 'Construction Administration']]
/** Project-specific clauses: always editable. Every other standard clause is the firm's standard wording. */
export const OPEN_CLAUSES = new Set(['1.1', '1.2', '1.3', '1.4', '2.2', '2.3', '2.10', '2.11', '2.12', '6.1', '6.2', '8.1', '8.3'])
export const LBL: Record<string, string> = { projName: 'Project name', projAddr: 'Project address', consultants: 'Consultants', phases: 'Number of phases', validity: 'Days fee is valid' }

const C = (id: string, title: string, body?: string[], kind?: string, sub?: boolean): Clause => ({
  id, title: title.replace(/\[\[(\w+)\]\]/g, (_, k) => '{' + LBL[k] + '}'),
  std: (body || []).map((b) => b.replace(/^>/, '')).join('\n').replace(/\[\[(\w+)\]\]/g, (_, k) => '{' + LBL[k] + '}'),
  kind: kind || 'text', sub: !!sub,
})

export const STANDARD: Section[] = [
      { n: 1, title: 'PROJECT OVERVIEW', initial: true, clauses: [
        C('1.1', 'Project Identification.', ['This Agreement pertains to the Project described above (the “Project”): [[projName]], located at [[projAddr]]. The Owner will retain, under a separate agreement, one or more contractors to construct the Project (the “Contractor”). The construction and services the Contractor provides are the “Work,” and the Owner–Contractor agreement together with the drawings and specifications for the Work are the “Contract Documents.”']),
        C('1.2', 'Project Intent and General Scope.', ['The Owner retains the Architect to provide professional architectural services for the Project as described in this Agreement and its exhibits (the “Services”). The Services are intended to support the Owner’s objectives for design, permitting (if included), and construction in a manner consistent with the Owner’s program, budget, and schedule.']),
        C('1.3', 'Project Program and Requirements.', ['The Owner shall provide, and the Architect may rely upon, the Owner’s description of the Project program, functional requirements, space needs, performance expectations, and any known constraints. The Architect shall review the Owner’s information and translate it into design intent consistent with the Services described herein.'], 'program'),
        C('1.4', 'Project Budget and Schedule.', ['The Owner shall establish a Project budget and desired schedule. The Architect shall consider the budget and schedule in performing the Services; however, the Architect does not control and is not responsible for Contractor pricing, labor/material availability, market conditions, permitting review timelines, or other factors beyond the Architect’s reasonable control.'])
      ] },
      { n: 2, title: 'ARCHITECT’S RESPONSIBILITIES, SCOPE OF WORK, & DURATION', initial: true, clauses: [
        C('2.1', 'Standard of Care.', ['The Architect shall perform its Services consistent with the professional skill and care ordinarily provided by architects practicing in the same or similar locality under the same or similar circumstances. No other standard of care, warranty, or guarantee, express or implied, is intended or shall be inferred.']),
        C('2.2', 'Scope of Services.', ['The Architect’s Services consist of those specifically identified in this Agreement (including the Exhibit(s) describing phases, scope, and deliverables). The Architect shall coordinate its Services with the services of the consultants identified in this Agreement. Services not expressly included are not part of the Architect’s scope and shall be treated as Additional Services only if authorized in writing by the Owner.']),
        C('2.3', 'Consultants.', ['Consultants included in this Agreement are as follows: [[consultants]]. The Architect may rely on the accuracy and completeness of the consultants’ services and instruments of service. The Architect is not responsible for the acts, omissions, or performance of consultants not under the Architect’s contract.', 'The Architect will coordinate their work with the Owner\'s contracted MEP and Structural Engineer.']),
        C('2.4', 'Owner’s Representative / Communications.', ['The Architect shall act as the Owner’s representative only to the extent described in this Agreement. The Architect has no authority to bind the Owner unless the Owner provides specific written authorization. The Architect shall communicate with the Owner and, as applicable, the Contractor and consultants to facilitate the progress of the Project.']),
        C('2.5', 'Codes, Permitting, and Authorities Having Jurisdiction.', ['The Architect shall assist the Owner and General Contractor in identifying and interpreting applicable codes and regulations that materially affect the design of the Project. The Architect does not guarantee approval by any authority having jurisdiction. Unless expressly included, the Architect is not responsible for permit expediting, filing fees, resubmission fees, third-party review fees, or agency responses outside the Architect’s reasonable control.']),
        C('2.6', 'Budget and Schedule.', ['The Architect shall consider the Owner’s stated budget and schedule in performing the Services. The Architect does not control, and is not responsible for, the cost of labor, materials, equipment, or the Contractor’s means and methods, pricing, bid climate, or market conditions. Any opinions of probable cost are opinions only and are not a guarantee.']),
        C('2.7', 'Construction Means and Methods; Site Safety.', ['The Architect is not responsible for, and shall have no control over, construction means, methods, techniques, sequences, or procedures, or for safety precautions and programs in connection with the Work. These are solely the Contractor’s responsibility. The Architect is not responsible for the acts or omissions of the Contractor, subcontractors, suppliers, or any persons performing portions of the Work.']),
        C('2.8', 'Site Visits and Observations.', ['The Architect’s site visits, if included, are for the limited purpose of becoming generally familiar with the progress and quality of the Work and to determine, in general, if the Work is proceeding in accordance with the Contract Documents. The Architect shall not be required to make exhaustive or continuous on-site inspections and shall not be responsible for the Contractor’s failure to carry out the Work in accordance with the Contract Documents.']),
        C('2.9', 'Reliance on Owner-Provided Information and Existing Conditions.', ['The Architect may rely on the accuracy and completeness of information, surveys, reports, test results, and other data furnished by the Owner or others. The Architect is not responsible for the accuracy of such information. Unless expressly included, the Architect is not responsible for services related to hazardous materials, environmental conditions, concealed or unknown conditions, or specialized investigations (including geotechnical, environmental, and surveying).']),
        C('2.10', 'Duration.', ['The Architect’s Services shall commence upon written authorization to proceed and shall continue through completion of the phases described in this Agreement. The Construction Administration phase, if included, shall be for the duration of construction as reasonably required to perform the Services described, and may be extended due to Project delays not caused by the Architect, as an Additional Service.']),
        C('2.11', 'The Architect’s Services consists of [[phases]].', [], 'phases'),
        C('2.12', 'Services not included in this Agreement.', [], 'excluded'),
        { ...C('2.12a', 'Revisions.', ['A “Minor Revision” is a change requested by the Owner that refines the approved design without altering the building footprint, room layout, building circulation, structural system, or exterior massing. Examples include changes to finishes, fixtures, or door and window locations within a wall. Minor Revisions are included in the rounds of revisions stated for each phase in Section 2.11. A “round” is one consolidated set of the Owner’s written comments, which the Architect incorporates and returns as one updated set of drawings. Changes that are not Minor Revisions, changes to a design the Owner approved in an earlier phase, and revisions beyond the stated rounds are Additional Services under Section 8.1.']), num: '2.13' },
        { ...C('2.13', 'Schedule.', ['For the purposes of this Agreement, Architecture Services begin on the effective date of this Agreement and end upon Project Closeout. Project Closeout shall be defined as the Architect’s completion and submission of the observation report to the Owner, verifying the Work has reached Substantial Completion. If Substantial Completion is not achieved, Project Closeout shall be deemed to occur upon completion of the Architect’s Services under this Agreement or termination under Section 5. Following this point, the Architect’s Services under this Agreement are considered complete, unless Additional Services are authorized in writing.', 'The Architect cannot be held accountable for delays to the design schedule caused by unforeseen conditions, regulatory reviews and approvals, changes requested by the Owner beyond the scope of this contract, or other circumstances beyond the Architect’s control.', 'Payment schedules are dictated by the milestone payments in Section 6.2.']), num: '2.14' },
      ] },
      { n: 3, title: 'OWNER’S RESPONSIBILITIES', initial: true, clauses: [
        C('3.1', 'Owner-Provided Information.', ['The Owner shall provide full, accurate, and timely information about the Project objectives, program, constraints, budget, and schedule. The Architect is entitled to rely on the accuracy and completeness of the Owner’s information, including information not provided by the Architect and information provided by the Owner’s consultants or vendors.']),
        C('3.2', 'Timely Decisions and Approvals.', ['The Owner shall review the Architect’s submissions and respond promptly, and shall furnish decisions and approvals in a timely manner consistent with the Project schedule. The Owner shall designate a representative with authority to act on the Owner’s behalf. Delay by the Owner in providing required information, approvals, or decisions may result in schedule impacts and may constitute grounds for equitable adjustments and/or Additional Services.']),
        C('3.3', 'Budget and Contingency.', ['The Owner shall establish and maintain a Project budget, including reasonable contingencies. The Owner acknowledges that bids and construction costs are affected by market conditions and contractor pricing and that the Architect does not control these factors. If the Owner’s budget becomes insufficient or is modified, the Owner shall promptly notify the Architect.']),
        C('3.4', 'Surveys, Geotechnical, Environmental, and Other Investigations.', ['Unless expressly included in the Architect’s Services, the Owner shall furnish at the Owner’s expense all required surveys and investigations, including without limitation: boundary and topographic survey; identification of property lines, easements, and rights-of-way; known utility locations (to the extent reasonably available); geotechnical engineering; and environmental testing and hazardous materials assessments, if necessary. The Owner shall provide these materials in a form suitable for design and coordination.']),
        C('3.5', 'Existing Conditions; Unforeseen Conditions.', ['The Owner acknowledges that concealed or unknown conditions may exist. The costs associated with investigation, redesign, remediation, or repairs required because of unforeseen conditions uncovered during demolition or construction shall be the responsibility of the Owner, except to the extent such costs are the responsibility of the Contractor under the construction contract. If such conditions are encountered, the Owner shall promptly direct appropriate investigation and corrective action by qualified parties.']),
        C('3.6', 'Owner’s Separate Consultants and Contractors.', ['If the Owner retains consultants, contractors, or vendors not under contract to the Architect, the Owner shall be responsible for their performance, coordination, and deliverables. The Architect may rely on the accuracy and completeness of their work product.'])
      ] },
      { n: 4, title: 'USE OF DOCUMENTS', initial: true, clauses: [
        C('4.1', 'Instruments of Service; Ownership.', ['The Drawings, Specifications, and other documents and instruments of service prepared by the Architect (the “Instruments of Service”) are and shall remain the property of the Architect, whether in paper, electronic, or other form. The Architect shall retain all common law, statutory, and other reserved rights in the Instruments of Service, including copyrights.']),
        C('4.2', 'Limited License to Owner.', ['Upon the Owner’s substantial performance of its obligations under this Agreement, including prompt payment of all undisputed sums due, the Architect grants to the Owner a nonexclusive, nontransferable license to use the Instruments of Service solely and exclusively for purposes of constructing, using, maintaining, altering, and adding to the Project.']),
        C('4.3', 'Restrictions on Use; No Reliance Without Architect.', ['The Owner shall not use the Instruments of Service for any other project, location, or purpose, and shall not permit their use by others, without the Architect’s prior written consent. Any reuse or reliance upon the Instruments of Service by the Owner or others without retaining the Architect for services related to such use shall be at the Owner’s sole risk.']),
        C('4.4', 'Indemnification for Unauthorized Use.', ['To the fullest extent permitted by law, the Owner shall indemnify and hold harmless the Architect, its consultants, and their officers, directors, employees, and agents from and against all claims, damages, losses, liabilities, costs, and expenses (including reasonable attorneys’ fees) arising out of or related to the Owner’s use or reliance upon the Instruments of Service without retaining the Architect.']),
        C('4.5', 'Electronic Transmissions; Copyright Representation.', ['When transmitting copyright-protected information for use on the Project, the transmitting party represents that it is either the copyright owner of such information or has obtained permission from the copyright owner to transmit such information for use on the Project.']),
        C('4.6', 'Governing Documents.', ['If the Architect provides electronic files (e.g., CAD, BIM, or other editable formats), such files are provided for convenience only. In the event of any conflict, the Architect’s issued PDF set (and any signed and sealed documents, if applicable) shall govern.'])
      ] },
      { n: 5, title: 'TERMINATION, SUSPENSION, OR ABANDONMENT', initial: true, clauses: [
        C('5.1', 'Compensation Upon Termination, Suspension, or Abandonment.', ['In the event of termination, suspension, or abandonment of the Project by the Owner for any reason, the Architect shall be compensated for all Services performed and Reimbursable Expenses incurred through the effective date of such termination, suspension, or abandonment, plus any reasonable costs incurred by the Architect as a result of such action.']),
        C('5.2', 'Suspension or Termination for Nonpayment.', ['The Owner’s failure to make undisputed payments in accordance with this Agreement shall constitute substantial nonperformance and shall be sufficient cause for the Architect to suspend or terminate Services. The Architect may suspend or terminate Services after providing written notice to the Owner and a seven (7) day opportunity to cure. Upon suspension, the Architect shall have no obligation to perform further Services until all undisputed sums due are paid, and the Architect shall be entitled to equitable adjustments in schedule and compensation resulting from the suspension.']),
        C('5.3', 'Termination for Cause.', ['If either party substantially fails to perform in accordance with the terms of this Agreement, the non-breaching party may terminate this Agreement after providing written notice and a seven (7) day opportunity to cure.']),
        C('5.4', 'Termination After Extended Suspension.', ['If the Project is suspended for more than ninety (90) consecutive days for reasons not the fault of the Architect, either the Architect or the Owner may terminate this Agreement upon not less than seven (7) days written notice to the other party.']),
        C('5.5', 'Agreement Term; Automatic Termination.', ['Except as otherwise expressly provided in this Agreement, this Agreement shall terminate one (1) year after the date of Substantial Completion.']),
        C('5.6', 'Definition of Substantial Completion for Agreement Termination Purposes.', ['For purposes of Section 5.5 only, if Substantial Completion is not achieved, any reference to Substantial Completion (including termination one year thereafter) shall be deemed to occur on the earlier of:', '>(a) completion of the Architect’s Services under this Agreement;', '>(b) termination of this Agreement under this Section 5; or', '>(c) suspension or abandonment of the Project for more than ninety (90) consecutive days.'])
      ] },
      { n: 6, title: 'PAYMENT AND COMPENSATION TO THE ARCHITECT', initial: true, clauses: [
        C('6.1', 'The Architect’s Compensation.', ['The Owner shall compensate the Architect in accordance with the milestone schedule below.']),
        C('6.2', 'Milestone Payment Schedule.', [], 'fees'),
        C('6.3', 'Invoicing; Condition Precedent to Deliverables.', ['Milestone payments identified above are due upon invoice and, where stated as a condition precedent, must be paid prior to the Architect’s release of the applicable deliverable(s) or submission(s). Delivery, transmission, or issuance of drawings and documents may be withheld until the applicable milestone payment is received.']),
        C('6.4', 'Payment Terms.', ['All other invoices are due upon receipt, except as otherwise stated in the milestone schedule above.']),
        C('6.5', 'Late Charges / Interest.', ['Amounts not paid within fifteen (15) days after the invoice date shall bear interest from the invoice date at the rate of one and one-half percent (1.5%) per month or the maximum lawful rate, whichever is less, charged on the unpaid balance until paid.']),
        C('6.6', 'Methods of Payment.', ['The Owner may pay invoices by check, by ACH bank transfer, by credit or debit card, by Zelle, or by wire transfer, through the Architect’s online client portal or invoice page or as otherwise directed in writing by the Architect. The payment methods offered may vary by invoice, and the Architect may add, change, or withdraw a payment method at any time.']),
        C('6.7', 'Third-Party Payment Processing.', ['Online card and ACH payments are processed by a third-party payment processor selected by the Architect (currently Stripe, Inc.), and the Owner’s use of that service is also subject to the processor’s terms. The Architect does not receive or store the Owner’s full card or bank account numbers. The Architect is not responsible for delays, outages, or errors of the processor, the Owner’s bank, or any payment network that are not caused by the Architect.']),
        C('6.8', 'Processing Fees.', ['Where an invoice states that a processing fee applies to a particular payment method, the amount of the fee will be shown to the Owner before the payment is submitted, and the Owner agrees to pay it in addition to the invoiced amount, to the extent permitted by law. No such fee applies where prohibited by law. The Owner may avoid any processing fee by paying with a method for which no fee is stated.']),
        C('6.9', 'Authorization of Electronic Payments.', ['By submitting a card or ACH payment through the Architect’s portal or invoice page, the Owner authorizes the Architect and its payment processor to charge or debit the designated account for the amount shown, and represents that the Owner is authorized to use that account. Unless otherwise agreed in writing, each such authorization is for a single payment. The Owner agrees that its electronic submission of a payment constitutes its signed authorization of that payment.']),
        C('6.10', 'When Payment Is Received.', ['A payment is deemed made only when the funds are finally received and settled in the Architect’s account. ACH bank transfers typically take several business days to settle, and the Architect may withhold any deliverable conditioned on that payment under Section 6.3 until the funds have settled. Zelle and wire payments generally cannot be reversed once sent; the Owner is responsible for confirming the recipient’s name and details before sending, and the Architect is not responsible for funds sent to an incorrect recipient.']),
        C('6.11', 'Returned, Reversed, or Disputed Payments.', ['If any payment is returned, reversed, recalled, or charged back for any reason, including insufficient funds, a closed account, or a dispute filed with the Owner’s bank or card issuer, then:', '>(a) the amount shall be treated as unpaid as of its original due date, and late charges under Section 6.5 shall apply;', '>(b) the Owner shall reimburse the Architect for any returned-payment, chargeback, or dispute fees charged to the Architect, and for the Architect’s reasonable costs of collection, including attorneys’ fees, to the extent permitted by law;', '>(c) the license granted under Section 4.2 shall be suspended, and the Owner shall not use the Instruments of Service, until the amount is paid in full; and', '>(d) the Architect may suspend Services under Section 5.2 and may require that any further payments be made by wire transfer or other guaranteed funds.', 'Before disputing a payment it authorized, the Owner agrees to contact the Architect in writing to resolve any billing question.']),
        C('6.12', 'Payment Instructions; Fraud Prevention.', ['The Architect’s bank and payment instructions are provided only through the Architect’s client portal or invoice page and will not be changed by email, text message, or telephone. Before sending any payment to instructions it received by other means, or to instructions that differ from those previously provided, the Owner shall confirm them by calling the Architect at a telephone number known to the Owner. The Architect is not responsible for any payment the Owner sends to instructions that were not issued by the Architect.'])
      ] },
      { n: 7, title: 'CLAIMS, MEDIATION, AND DISPUTE RESOLUTION', initial: true, clauses: [
        C('7.1', 'Definition of Claim.', ['A “Claim” is a demand, dispute, or other matter in question between the Owner and the Architect arising out of or relating to this Agreement or the Project.']),
        C('7.2', 'Notice of Claim; Initial Resolution.', ['The party asserting a Claim shall give written notice to the other party describing the Claim in reasonable detail. The parties shall first attempt in good faith to resolve the Claim by direct discussions between representatives authorized to settle the Claim.']),
        C('7.3', 'Mediation as Condition Precedent.', ['Any Claim subject to this Section shall, as a condition precedent to the institution of litigation or binding dispute resolution, be submitted to mediation. The parties shall endeavor to commence mediation within thirty (30) days after a written request for mediation is delivered to the other party, unless the parties agree otherwise in writing.']),
        C('7.4', 'Mediation Administration; Costs.', ['Mediation shall be administered by the American Arbitration Association (“AAA”) under its Construction Industry Mediation Procedures in effect on the date of the request, unless the parties agree in writing to a different mediator or procedure. The parties shall share the mediator’s fee and any administrative fees equally, and each party shall bear its own attorneys’ fees and costs for the mediation, unless otherwise awarded by the tribunal in a subsequent proceeding.']),
        C('7.5', 'Exceptions Permitting Immediate Relief.', ['The parties may, by mutual written agreement, proceed to litigation or binding dispute resolution without mediation only where:', '>(a) the Claim seeks temporary, preliminary, or emergency injunctive relief; or', '>(b) a statute of limitation or other filing deadline would be materially prejudiced by completing mediation first.']),
        C('7.6', 'Arbitration or Litigation (Select One).', ['After mediation, and only after mediation is concluded by written settlement agreement, mediator declaration of impasse, failure to commence within the timeframe above (absent the requesting party’s delay), or other written conclusion of the mediation process, the Claim shall be resolved as follows (if neither option is selected, the parties agree that binding arbitration shall apply):'], 'dispute'),
        C('7.7', 'Governing Law; Venue / Hearing Location.', ['This Agreement shall be governed by the law of the state where the Project is located. If litigation is selected, venue shall lie in the county where the Project is located, unless the parties agree otherwise in writing. If arbitration is selected, the arbitration hearing location shall be the county where the Project is located, unless the parties agree otherwise in writing.']),
        C('7.8', 'Consolidation and Joinder.', ['No arbitration shall include, by consolidation or joinder, additional persons or entities not a party to this Agreement except by written consent of all parties to the arbitration, consistent with applicable arbitration rules.']),
        C('7.9', 'Continued Performance.', ['Unless otherwise agreed in writing, the Architect shall continue to perform Services and the Owner shall continue to make payments of undisputed amounts due during the pendency of any Claim, mediation, arbitration, or litigation.']),
        C('7.10', 'Survival.', ['The obligations in this Section 7 shall survive termination or completion of this Agreement.'])
      ] },
      { n: 8, title: 'OTHER SERVICES AND CONDITIONS', initial: true, clauses: [
        C('8.1', 'Additional Services.', ['At the request of the Owner, the Architect shall provide services not included in this Agreement for additional compensation. Such services may include 3-D renderings or drawings beyond those necessary outlined in this Agreement for design; any changes to the floor plan that alter the room layouts or building circulation after Schematic Design (SD); meetings or letters for regulatory review; coordination or review of changes in the Work or the Contractor’s requests for substitutions of materials and systems; extra work required by signature design features or specialty products/appliances that require custom fittings; work performed for the purpose of obtaining design approval by historic overlay districts, homeowners’ associations, neighborhood design guidelines, and other applicable regulations beyond standard zoning and code compliance; and additional design work related to changes in scope, schedule, or budget. The Owner may extend these limits by approving the Architect’s proposal for Additional Services. Additional Services will be charged at an hourly rate:'], 'rates'),
        C('8.2', 'Reimbursable Expenses.', ['Printed drawings required after finalized construction documentation set, postage, fees related to city or HOA submittals will all be charged as “reimbursable” with a 10% service fee.']),
        C('8.3', 'Print Charges.', [], 'prints'),
        C('8.4', 'General Conditions.', []),
        C('8.4.1', 'Proposal Validity; Fee Valid for Limited Time.', ['The Architect’s fees and other amounts quoted in this Agreement are valid for [[validity]] days from the date of this Agreement. If the Project is not authorized to proceed within such period, the Architect may revise its fees to reflect changed circumstances, scope, or schedule.'], 'text', true),
        C('8.4.2', 'Owner Cancellation; Notice; Compensation.', ['The Owner may cancel the Architect’s Services for cause or for the Owner’s convenience at any time upon written notice. The Owner shall be responsible for payment of Services performed and Reimbursable Expenses incurred through the effective date of cancellation, in an amount commensurate with the Work performed. The Owner shall provide at least two (2) weeks’ advance written notice prior to cancellation.'], 'text', true),
        C('8.4.3', 'Nonpayment; Stop Work; Remedies.', ['If the Owner fails to pay undisputed amounts when due and such failure is not cured within seven (7) days after receipt of written notice, the Architect may suspend performance or stop work. The Architect shall have all remedies available at law or in equity as a result of the Owner’s breach. The Architect shall not be responsible for damages or delays to the Owner caused by the suspension or stoppage of the Architect’s Services due to nonpayment.'], 'text', true),
        C('8.4.4', 'Revisions After Issuance of Final Construction Documents.', ['Revisions, addenda, and re-issuances requested after issuance of the final Construction Documents shall be compensated as Additional Services, unless such revisions are required due to the Architect’s negligent errors or omissions.'], 'text', true),
        C('8.4.5', 'Marketing and Promotion.', ['The Architect may use drawings, renderings, and photographs of the Project taken before, during, and after construction for the Architect’s marketing, portfolio, award submissions, and professional promotion, unless the Owner provides written notice of a reasonable confidentiality restriction prior to such use.'], 'text', true),
        C('8.4.6', 'Waiver of Consequential Damages.', ['To the fullest extent permitted by law, the Owner and Architect waive all claims against each other for special, indirect, incidental, or consequential damages arising out of or relating to this Agreement, including loss of profits, loss of financing, loss of use, or loss of business opportunities.'], 'text', true),
        C('8.4.7', 'Limitation of Liability.', ['To the fullest extent permitted by law, the total liability of the Architect to the Owner for all claims arising out of or relating to this Agreement shall not exceed the total compensation paid to the Architect under this Agreement. This limitation applies to all causes of action and to indemnification obligations, except to the extent prohibited by law.'], 'text', true),
        C('8.4.8', 'Independent Contractor; No Agency.', ['The Architect is an independent contractor. Nothing in this Agreement creates an employment relationship, agency, joint venture, or partnership between the Architect and Owner, and neither party has authority to bind the other except as expressly stated in writing.'], 'text', true),
        C('8.4.9', 'Entire Agreement; Amendments.', ['This Agreement, together with its exhibits and addenda, constitutes the entire agreement between the parties relating to the Project and supersedes all prior or contemporaneous negotiations, understandings, agreements, covenants, and representations. No amendment or modification is valid unless in writing and signed by both parties.'], 'text', true),
        C('8.4.10', 'Architect Indemnification of Owner (Negligence-Based; Proportional).', ['To the maximum extent permitted by law, the Architect shall indemnify and hold harmless the Owner and the Owner’s officers, directors, employees, and agents from and against claims, damages, losses, and expenses, including reasonable attorneys’ fees, but only to the extent finally determined to be caused by the negligent acts or omissions of the Architect or those directly retained by the Architect in the performance of professional services under this Agreement. The Architect shall not be required to defend the Owner and shall not be responsible for the acts or omissions of the Owner, the Contractor, subcontractors, suppliers, or other persons or entities not under the Architect’s control. The Architect’s obligation under this Section is limited to the Architect’s proportional responsibility.'], 'text', true),
        C('8.4.11', 'Professional Liability Insurance (E&O).', ['The Architect shall obtain and maintain professional liability (errors and omissions) insurance covering claims arising out of the Architect’s Services. Minimum limits shall be $1,000,000 per claim and $1,000,000 annual aggregate (or equivalent). The Architect shall maintain such coverage through termination of this Agreement.'], 'text', true)
      ] }
    ]

export type PhaseRow = { key: string; ab: string; name: string; p: PhaseDoc; x?: number }
/** 2.11's phases in print order: the standard phases, each followed by the custom phases placed after it. */
export function phaseRows(doc: Pick<DocState, 'ph' | 'xph' | 'phOrder'>): PhaseRow[] {
  const xs = doc.xph ?? []
  const after = (code: string) => xs.map((x, i) => ({ x, i })).filter(({ x }) => x.after === code)
    .map(({ x, i }): PhaseRow => ({ key: 'x:' + x.id, ab: x.ab, name: x.name || 'Custom Phase', p: x, x: i }))
  const known = new Set(['', ...PHN.map(([k]) => k)])
  const rows: PhaseRow[] = after('')
  PHN.forEach(([ab, name]) => { const p = doc.ph[ab]; if (p) rows.push({ key: ab, ab, name: p.name?.trim() || name, p }); rows.push(...after(ab)) })
  xs.forEach((x, i) => { if (!known.has(x.after)) rows.push({ key: 'x:' + x.id, ab: x.ab, name: x.name || 'Custom Phase', p: x, x: i }) })
  if (!doc.phOrder?.length) return rows
  // saved order first; a phase missing from it goes right after the phase before it in the default order
  const by = new Map(rows.map((r) => [r.key, r]))
  const out = doc.phOrder.filter((k) => by.has(k)).map((k) => by.get(k)!)
  rows.forEach((r, i) => {
    if (out.includes(r)) return
    const prev = i > 0 ? out.indexOf(rows[i - 1]) : -1
    out.splice(prev + 1, 0, r)
  })
  return out
}

/** 2.11 rows as printed: label is the clause number ("2.11.3"); rows left out of the final have shown = false. */
export function numberedPhases(doc: Pick<DocState, 'ph' | 'xph' | 'phOff' | 'phOrder'>): (PhaseRow & { label: string; shown: boolean })[] {
  let n = 0
  return phaseRows(doc).map((r) => {
    const shown = r.p.on || doc.phOff !== 'hide'
    if (shown) n++
    const own = String(r.p.num ?? '').trim()
    return { ...r, shown, label: shown ? '2.11.' + (own || n) : '' }
  })
}

const PH = (on: boolean, meet: number, rev: number, scope: string, deliv: string): PhaseDoc => ({ on, meet, rev, scope, deliv })
export const PHASE_DEFAULTS = (): Record<string, PhaseDoc> => ({
        CE: PH(true, 3, 3, 'Develop conceptual site plan illustrating building placement, circulation, parking, pedestrian access, and outdoor spaces.\nDevelop conceptual building elevations and architectural character for the commercial, office, and townhome buildings.\nPrepare conceptual ground-floor plans identifying primary spaces, circulation, and anticipated utility locations.\nDevelop three-dimensional perspectives illustrating building massing, scale, and architectural character.\nProduce photorealistic renderings of the proposed development.\nConduct up to [meetings] meetings with the Owner to review conceptual drawings and design direction.\nIncorporate up to [revisions] rounds of Owner-requested revisions to the conceptual design.', 'Conceptual Site Plan\nConceptual Floor Plans with Preliminary Utility Locations\nConceptual Exterior Elevations\nConceptual Building Perspectives\nPhotorealistic Renderings\nConceptual / Exploratory Drawing Package (PDF)'),
        SD: PH(false, 2, 2, 'Develop schematic floor plans from the approved conceptual design.\nPrepare a preliminary code analysis (occupancy, egress, and accessibility).\nDevelop schematic exterior elevations and building sections.\nConduct up to [meetings] meetings with the Owner to review the schematic design.\nIncorporate up to [revisions] rounds of Owner-requested revisions to the schematic design.', 'Schematic Floor Plans\nSchematic Exterior Elevations\nBuilding Sections\nPreliminary Code Analysis\nSchematic Design Package (PDF)'),
        DD: PH(false, 2, 2, 'Refine plans, elevations, and sections from the approved schematic design.\nDevelop wall types and door and window schedules.\nCoordinate the design with the consultants identified in this Agreement.\nConduct up to [meetings] meetings with the Owner to review the design development drawings.\nIncorporate up to [revisions] rounds of Owner-requested revisions.', 'Design Development Plans, Elevations & Sections\nWall Types\nDoor & Window Schedules\nDesign Development Package (PDF)'),
        CD: PH(false, 2, 1, 'Prepare dimensioned floor plans, reflected ceiling plans, elevations, sections, wall sections, and details.\nPrepare code and accessibility sheets and schedules.\nCoordinate the construction documents with the consultants identified in this Agreement.\nConduct up to [meetings] meetings with the Owner to review the construction documents.\nIncorporate up to [revisions] round of Owner-requested revisions prior to issuance.', 'Construction Document Set (PDF), signed and sealed\nCode & Accessibility Sheets\nSchedules & Specifications on Sheets'),
        BN: PH(false, 1, 1, 'Respond to bidder questions during the bid period.\nPrepare addenda as required to clarify the construction documents.\nAttend up to [meetings] pre-bid or bid review meetings.', 'Addenda (PDF)\nBidder Question Responses'),
        PM: PH(false, 1, 2, 'Prepare and submit the permit application package to the authority having jurisdiction.\nRespond to up to [revisions] rounds of plan review comments.\nAttend up to [meetings] meetings with the authority having jurisdiction.', 'Permit Submission Package\nPlan Review Comment Responses'),
        CA: PH(false, 4, 0, 'Conduct up to [meetings] site visits during construction.\nRespond to Contractor requests for information (RFIs).\nReview shop drawings and submittals for general conformance with the design intent.\nReview the Contractor’s applications for payment.\nPrepare an Observation Report at Substantial Completion.', 'Field Reports\nRFI Responses\nSubmittal Reviews\nObservation Report')
})

export const EXCLUDED_DEFAULT = (): { t: string; on: boolean }[] => ['Full Architecture Services', 'MEP Engineering', 'Structural Engineering', 'Permit submission to the city (to be handled by the General Contractor)', 'Interior Design (e.g., selection of furniture, custom cabinetry design, custom lighting fixtures, etc.)', 'Civil Engineering', 'Site Surveying', 'Geotechnical Engineering', 'Anything else not explicitly stated in this Agreement, either consultant, work, or trades.'].map((t) => ({ t, on: true }))

export const BLANK_FIELDS: Record<string, string> = {
  date: '', validity: '60', signer: 'Joshua Abaya, Architect',
  ownerName: '', ownerAddr: '', ownerPhone: '', ownerEmail: '',
  archContacts: 't: (214) 606-0951\ne: jo@abayadesignstudio.com\njoshua@abayadesignstudio.com\nmicah@abayadesignstudio.com',
  projName: '', projAddr: '', projSize: '', projType: 'S',
  progTitle: '', progIntro: '', progItems: '',
  consultants: 'N/A', fee: '0', dispute: 'a', rP: '300', rPA: '250', rD: '150',
}

/** A fresh agreement: blank fill points, only CE on, standard payments. */
export function newDoc(prefill: Partial<Record<string, string>> = {}, phaseFees: Record<string, number> = {}): DocState {
  const ph = PHASE_DEFAULTS()
  const codes = Object.keys(phaseFees)
  Object.keys(ph).forEach((k) => { ph[k].on = codes.length ? codes.includes(k) : k === 'CE' })
  const fee = Object.values(phaseFees).reduce((a, b) => a + b, 0)
  const today = new Date()
  const iso = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, '0')}-${String(today.getDate()).padStart(2, '0')}`
  const v: Record<string, string> = { ...BLANK_FIELDS, date: iso, firmName: FIRM_LEGAL_NAME, ...Object.fromEntries(Object.entries(prefill).filter(([, x]) => x != null)) as Record<string, string> }
  if (fee) v.fee = String(fee)
  return {
    v, ph,
    pay: [
      { label: 'Payment 1 (Down Payment)', due: 'Due at contract signing', phase: '', pct: '50' },
      { label: 'Payment 2', due: 'Due prior to release of final drawings', phase: '', pct: '50' },
    ],
    ex: EXCLUDED_DEFAULT(), off: {}, edits: {}, custom: [],
  }
}

/** Common abbreviations in the firm's agreements, used to suggest a key from the agreement's own text. */
export const ABBR_DICT: Record<string, string> = {
  AAA: 'American Arbitration Association', ACH: 'Automated Clearing House (bank transfer)', 'A/C': 'Air-conditioned (area)', ADA: 'Americans with Disabilities Act',
  BIM: 'Building Information Modeling', BN: 'Bidding & Negotiation phase', CA: 'Construction Administration phase', CAD: 'Computer-Aided Design',
  CD: 'Construction Documents phase', CE: 'Conceptual / Exploratory phase', COA: 'Certificate of Appropriateness (Near Southside design approval)',
  DD: 'Design Development phase', 'E&O': 'Errors and Omissions (professional liability insurance)', HVAC: 'Heating, Ventilation and Air Conditioning',
  IRS: 'Internal Revenue Service', MD: 'Doctor of Medicine', MEP: 'Mechanical, Electrical and Plumbing', PDC: 'Pre-Development Conference (City of Fort Worth)',
  PDF: 'Portable Document Format', PFO: 'Partial Interior Finish-Out', PM: 'Permitting phase', RAS: 'Registered Accessibility Specialist',
  RFI: 'Request for Information', RFIs: 'Requests for Information', SD: 'Schematic Design phase', SF: 'Square feet', TAS: 'Texas Accessibility Standards',
  TDLR: 'Texas Department of Licensing and Regulation', UDC: 'Urban Design Commission', ZDR: 'Zoning, Design Review & Site Approvals phase',
}
