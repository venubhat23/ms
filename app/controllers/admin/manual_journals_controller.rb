class Admin::ManualJournalsController < Admin::ApplicationController
  before_action :set_journal, only: [:show, :edit, :update, :destroy, :publish, :mark_draft, :clone]
  before_action :load_form_data, only: [:new, :create, :edit, :update, :clone]

  def index
    scope = ManualJournal.includes(:created_by, :store, manual_journal_lines: :ledger_account)
    @status = %w[draft published].include?(params[:status]) ? params[:status] : 'all'
    scope = scope.where(status: @status) unless @status == 'all'
    scope = scope.where('manual_journals.journal_date >= ?', params[:from]) if params[:from].present?
    scope = scope.where('manual_journals.journal_date <= ?', params[:to]) if params[:to].present?
    if params[:account_id].present?
      scope = scope.where(id: ManualJournalLine.where(ledger_account_id: params[:account_id]).select(:manual_journal_id))
    end
    if params[:search].present?
      q = "%#{params[:search].strip}%"
      scope = scope.where('manual_journals.notes ILIKE :q OR manual_journals.reference_number ILIKE :q OR CAST(manual_journals.journal_number AS TEXT) = :n OR ' \
                          'manual_journals.id IN (SELECT manual_journal_id FROM manual_journal_lines WHERE description ILIKE :q OR contact_name ILIKE :q)',
                          q: q, n: params[:search].strip.delete('#'))
    end

    # Totals run on a scope without the includes: SUM on a relation that includes
    # a has_many joins the line rows and would count each journal once per line.
    # All queries go out together on background connections.
    totals = scope.except(:includes).async_pick(Arel.sql('COUNT(*)'), Arel.sql('COALESCE(SUM(manual_journals.total_amount), 0)'))
    draft_count = ManualJournal.drafts.async_count
    month         = Date.current.beginning_of_month..Date.current.end_of_month
    month_expense = ManualJournalLine.joins(:manual_journal, :ledger_account).merge(ManualJournal.published)
                                     .where(manual_journals: { journal_date: month })
                                     .where(ledger_accounts: { account_type: %w[expense cost_of_goods_sold other_expense] })
                                     .async_sum('manual_journal_lines.debit - manual_journal_lines.credit')
    @accounts = LedgerAccount.ordered.load_async

    @per_page = listing_per_page
    @page = [params[:page].to_i, 1].max
    @journals = scope.recent.offset((@page - 1) * @per_page).limit(@per_page).load_async

    @count, @total_amount = totals.value
    @total_amount  = @total_amount.to_f
    @draft_count   = draft_count.value
    @month_expense = month_expense.value.to_f
    @total_pages   = [(@count.to_f / @per_page).ceil, 1].max
  end

  def show; end

  def new
    @journal = ManualJournal.new(journal_date: Date.current, journal_number: ManualJournal.next_number, reporting_method: 'accrual_and_cash')
    2.times { |i| @journal.manual_journal_lines.build(position: i) }
  end

  def clone
    source = @journal
    @journal = ManualJournal.new(source.attributes.slice('reference_number', 'notes', 'reporting_method', 'currency', 'store_id', 'payment_mode', 'bank_narration')
                                       .merge(journal_date: Date.current, journal_number: ManualJournal.next_number))
    source.manual_journal_lines.each do |l|
      @journal.manual_journal_lines.build(l.attributes.slice('ledger_account_id', 'description', 'contact_name', 'debit', 'credit', 'position'))
    end
    render :new
  end

  def create
    @journal = ManualJournal.new(journal_params)
    @journal.created_by = current_user
    apply_status(@journal)
    if @journal.save
      redirect_to admin_manual_journal_path(@journal), notice: "Journal ##{@journal.journal_number} #{@journal.published? ? 'published' : 'saved as draft'}."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    @journal.assign_attributes(journal_params)
    apply_status(@journal)
    if @journal.save
      redirect_to admin_manual_journal_path(@journal), notice: "Journal ##{@journal.journal_number} updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @journal.destroy!
    redirect_to admin_manual_journals_path, notice: "Journal ##{@journal.journal_number} deleted."
  end

  def publish
    @journal.publish!
    redirect_to admin_manual_journal_path(@journal), notice: 'Journal published — account balances updated.'
  end

  def mark_draft
    @journal.mark_draft!
    redirect_to admin_manual_journal_path(@journal), notice: 'Journal moved back to draft.'
  end

  private

  def set_journal
    @journal = ManualJournal.includes(manual_journal_lines: :ledger_account).find(params[:id])
  end

  def load_form_data
    # Independent lookups, sent together on background connections.
    @stores = Store.order(:name).load_async
    vendor_names = Vendor.order(:name).limit(500).async_pluck(:name)
    customer_names = Customer.limit(1000).order(:first_name)
                             .async_pluck(Arel.sql("TRIM(CONCAT_WS(' ', first_name, last_name))"))
    staff_names = StaffMember.order(:name).limit(300).async_pluck(:name) if defined?(StaffMember)
    @account_options = LedgerAccount.grouped_options
    @contacts = (vendor_names.value + customer_names.value + (staff_names ? staff_names.value : []))
                .compact.map(&:strip).reject(&:empty?).uniq
  end

  def apply_status(journal)
    if params[:commit_action] == 'publish'
      journal.status = 'published'
      journal.published_at ||= Time.current
    elsif params[:commit_action] == 'draft'
      journal.status = 'draft'
      journal.published_at = nil
    end
  end

  def journal_params
    params.require(:manual_journal).permit(
      :journal_date, :journal_number, :reference_number, :notes, :reporting_method, :store_id,
      :payment_mode, :bank_date, :bank_narration, :opening_balance, :closing_balance,
      manual_journal_lines_attributes: [:id, :ledger_account_id, :description, :contact_name, :debit, :credit, :position, :_destroy]
    )
  end
end
