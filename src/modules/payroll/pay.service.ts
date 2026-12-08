import { logger } from '../../config/logger.js';
import { ApiError } from '../../utils/ApiError.js';
import { COUNTRY_CODES, type CountryCode } from '../../utils/countries.js';
import { DEFAULT_RATE_PERIOD, RATE_PERIODS, type RatePeriod } from '../../utils/assignments.js';
import { hoursToMinutes } from '../timesheets/timesheets.rules.js';
import { AUDIT_TIME_ZONE } from '../audit/audit.time.js';
import * as repository from './pay.repository.js';
import {
  computePay,
  CONTRACT_TYPES,
  DEFAULT_PAY_TERMS,
  DEFAULT_PAYROLL_RULES,
  hourlyRateFor,
  legalWeeklyHoursOn,
  rateOn,
  weeklyHoursOn,
  type ContractType,
  type PayBreakdown,
  type PayrollRules,
  type PayTerms,
  type WeeklyHoursChange,
} from './pay.rules.js';
import {
  toPayTermsColumns,
  type CreateWeeklyHoursInput,
  type ListPayAssignmentsQuery,
  type PayrollRulesInput,
  type UpdatePayTermsInput,
} from './pay.schema.js';

export type PayTermsView = {
  contractType: ContractType;
  countryCode: CountryCode;
  hoursDivisor: number;
  dailyHours: number;
  overtimeMultiplier: number;
  holidayMultiplier: number;
};

export type WeeklyHoursView = {
  id: number;
  effectiveFrom: string;
  weeklyHours: number;
};

export type PayrollRulesView = PayrollRules & {
  countryCode: string;
  configured: boolean;
  updatedAt: string | null;
  weeklyHours: WeeklyHoursView[];
  legalWeeklyHours: WeeklyHoursChange[];
};

const todayFormatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: AUDIT_TIME_ZONE,
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
});

function todayInAppZone(): string {
  return todayFormatter.format(new Date());
}

function oneOf<T extends string>(values: readonly T[], value: string, fallback: T): T {
  return (values as readonly string[]).includes(value) ? (value as T) : fallback;
}

export function ratePeriodOf(value: string): RatePeriod {
  return oneOf(RATE_PERIODS, value, DEFAULT_RATE_PERIOD);
}

export function toPayTermsView(
  record: Omit<repository.PayTermsRecord, 'pay_rate' | 'currency' | 'rate_period'>,
): PayTermsView {
  return {
    contractType: oneOf(CONTRACT_TYPES, record.contract_type, DEFAULT_PAY_TERMS.contractType),
    countryCode: oneOf(COUNTRY_CODES, record.country_code, DEFAULT_PAY_TERMS.countryCode),
    hoursDivisor: Number(record.hours_divisor),
    dailyHours: Number(record.daily_hours),
    overtimeMultiplier: Number(record.overtime_multiplier),
    holidayMultiplier: Number(record.holiday_multiplier),
  };
}

export function toRateChanges(records: repository.RateChangeRecord[] | null | undefined) {
  return (records ?? []).map((record) => ({
    effectiveFrom: record.effective_from,
    payRate: Number(record.pay_rate),
    ratePeriod: ratePeriodOf(record.rate_period),
  }));
}

export function toPayTerms(
  record: repository.PayTermsRecord & { rate_changes?: repository.RateChangeRecord[] | null },
): PayTerms {
  return {
    payRate: Number(record.pay_rate),
    ratePeriod: ratePeriodOf(record.rate_period),
    rateChanges: toRateChanges(record.rate_changes),
    ...toPayTermsView(record),
  };
}

function toPayrollRules(record: repository.PayrollRulesRecord): PayrollRules {
  return {
    overtimeMultiplier: Number(record.overtime_multiplier),
    overtimeTripleMultiplier: Number(record.overtime_triple_multiplier),
    weeklyDoubleOvertimeHours:
      record.weekly_double_overtime_hours === null
        ? null
        : Number(record.weekly_double_overtime_hours),
    holidayMultiplier: Number(record.holiday_multiplier),
    sundayMultiplier: Number(record.sunday_multiplier),
  };
}

function toWeeklyHoursView(record: repository.WeeklyHoursRecord): WeeklyHoursView {
  return {
    id: record.id,
    effectiveFrom: record.effective_from,
    weeklyHours: Number(record.weekly_hours),
  };
}

function toWeeklyHoursChanges(
  rows: { country_code: string; effective_from: string; weekly_hours: number }[],
  countryCode: string,
): WeeklyHoursChange[] {
  return rows
    .filter((row) => row.country_code === countryCode)
    .map((row) => ({ effectiveFrom: row.effective_from, weeklyHours: Number(row.weekly_hours) }));
}

function toPayrollRulesView(
  countryCode: string,
  record: repository.PayrollRulesRecord | undefined,
  weeklyHours: repository.WeeklyHoursRecord[],
  legal: repository.LegalWeeklyHoursRecord[],
): PayrollRulesView {
  return {
    countryCode,
    configured: Boolean(record),
    updatedAt: record?.updated_at ?? null,
    ...(record ? toPayrollRules(record) : DEFAULT_PAYROLL_RULES),
    weeklyHours: weeklyHours
      .filter((row) => row.country_code === countryCode)
      .map(toWeeklyHoursView),
    legalWeeklyHours: toWeeklyHoursChanges(legal, countryCode),
  };
}

export async function listPayrollRules(): Promise<PayrollRulesView[]> {
  const [records, weeklyHours, legal] = await Promise.all([
    repository.findPayrollRules(),
    repository.findWeeklyHours(),
    repository.findLegalWeeklyHours(),
  ]);
  return records.map((record) =>
    toPayrollRulesView(record.country_code, record, weeklyHours, legal),
  );
}

export async function getPayrollRules(countryCode: CountryCode): Promise<PayrollRulesView> {
  const [[record], weeklyHours, legal] = await Promise.all([
    repository.findPayrollRules([countryCode]),
    repository.findWeeklyHours([countryCode]),
    repository.findLegalWeeklyHours([countryCode]),
  ]);
  return toPayrollRulesView(countryCode, record, weeklyHours, legal);
}

export async function addWeeklyHours(
  countryCode: CountryCode,
  input: CreateWeeklyHoursInput,
  actorId: number,
): Promise<PayrollRulesView> {
  if (input.effectiveFrom <= todayInAppZone()) {
    throw new ApiError(
      422,
      'El limite de horas debe iniciar en una fecha futura',
      'WEEKLY_HOURS_NOT_FUTURE',
      { field: 'effectiveFrom' },
    );
  }

  const legal = await repository.findLegalWeeklyHours([countryCode]);
  const legalMax = legalWeeklyHoursOn(
    toWeeklyHoursChanges(legal, countryCode),
    input.effectiveFrom,
  );

  if (legalMax !== null && input.weeklyHours > legalMax) {
    throw new ApiError(
      422,
      'El limite de horas supera el tope legal para esa fecha',
      'WEEKLY_HOURS_ABOVE_LEGAL',
      { field: 'weeklyHours', max: legalMax },
    );
  }

  await repository.insertWeeklyHours({
    country_code: countryCode,
    effective_from: input.effectiveFrom,
    weekly_hours: input.weeklyHours,
    created_by: actorId,
  });

  logger.info(
    { countryCode, effectiveFrom: input.effectiveFrom, createdBy: actorId },
    'Limite de horas por semana programado',
  );

  return getPayrollRules(countryCode);
}

export async function removeWeeklyHours(
  countryCode: CountryCode,
  weeklyHoursId: number,
  actorId: number,
): Promise<PayrollRulesView> {
  const changes = await repository.findWeeklyHours([countryCode]);
  const change = changes.find((candidate) => candidate.id === weeklyHoursId);

  if (!change) {
    throw ApiError.notFound('El limite de horas no existe en este pais');
  }

  if (change.effective_from <= todayInAppZone()) {
    throw new ApiError(
      409,
      'Solo se pueden eliminar limites que aun no inician',
      'WEEKLY_HOURS_IN_EFFECT',
    );
  }

  await repository.deleteWeeklyHours(weeklyHoursId, countryCode);

  logger.info({ countryCode, weeklyHoursId, removedBy: actorId }, 'Limite de horas por semana eliminado');

  return getPayrollRules(countryCode);
}

export async function savePayrollRules(
  countryCode: CountryCode,
  input: PayrollRulesInput,
  actorId: number,
): Promise<PayrollRulesView> {
  const record = await repository.upsertPayrollRules({
    country_code: countryCode,
    overtime_multiplier: input.overtimeMultiplier,
    overtime_triple_multiplier: input.overtimeTripleMultiplier,
    weekly_double_overtime_hours: input.weeklyDoubleOvertimeHours,
    holiday_multiplier: input.holidayMultiplier,
    sunday_multiplier: input.sundayMultiplier,
    updated_by: actorId,
  });

  logger.info({ countryCode, updatedBy: actorId }, 'Reglas de nomina actualizadas');

  const [weeklyHours, legal] = await Promise.all([
    repository.findWeeklyHours([countryCode]),
    repository.findLegalWeeklyHours([countryCode]),
  ]);

  return toPayrollRulesView(countryCode, record, weeklyHours, legal);
}

function dateBounds(records: repository.TimesheetPayRecord[]): { from: string; to: string } {
  return records.reduce(
    (bounds, record) => ({
      from: record.week_start_date < bounds.from ? record.week_start_date : bounds.from,
      to: record.week_end_date > bounds.to ? record.week_end_date : bounds.to,
    }),
    { from: records[0]!.week_start_date, to: records[0]!.week_end_date },
  );
}

async function holidaySets(
  records: repository.TimesheetPayRecord[],
  countryCodes: string[],
): Promise<Map<string, Set<string>>> {
  if (!countryCodes.length) return new Map();

  const rows = await repository.findHolidayDates({ countryCodes, ...dateBounds(records) });
  const sets = new Map<string, Set<string>>();

  for (const row of rows) {
    const set = sets.get(row.country_code) ?? new Set<string>();
    set.add(row.holiday_date);
    sets.set(row.country_code, set);
  }

  return sets;
}

async function payrollRulesByCountry(
  records: repository.TimesheetPayRecord[],
): Promise<Map<string, PayrollRules>> {
  const countryCodes = [
    ...new Set(
      records
        .filter((record) => record.assignment?.contract_type === 'PAYROLL')
        .map((record) => record.assignment!.country_code),
    ),
  ];

  const rows = await repository.findPayrollRules(countryCodes);

  return new Map(rows.map((row) => [row.country_code, toPayrollRules(row)]));
}

async function weeklyHoursByCountry(
  countryCodes: string[],
): Promise<Map<string, WeeklyHoursChange[]>> {
  const rows = await repository.findWeeklyHours(countryCodes);
  const changes = new Map<string, WeeklyHoursChange[]>();

  for (const row of rows) {
    const list = changes.get(row.country_code) ?? [];
    list.push({ effectiveFrom: row.effective_from, weeklyHours: Number(row.weekly_hours) });
    changes.set(row.country_code, list);
  }

  return changes;
}

export async function weeklyHoursFor(countryCode: string, isoDate: string): Promise<number> {
  const changes = await weeklyHoursByCountry([countryCode]);
  return weeklyHoursOn(changes.get(countryCode) ?? [], isoDate);
}

const FROZEN_STATUSES = ['APPROVED', 'CLOSED', 'PAID'];

export async function payForTimesheets(ids: number[]): Promise<Map<number, PayBreakdown>> {
  const uniqueIds = [...new Set(ids)];
  const result = new Map<number, PayBreakdown>();

  if (!uniqueIds.length) return result;

  for (const frozen of await repository.findFrozenPay(uniqueIds)) {
    result.set(frozen.timesheet_id, frozen.breakdown as PayBreakdown);
  }

  const pending = uniqueIds.filter((id) => !result.has(id));
  if (!pending.length) return result;

  const records = await repository.findTimesheetsForPay(pending);

  if (!records.length) return result;

  const countryCodes = [
    ...new Set(
      records.flatMap((record) => (record.assignment ? [record.assignment.country_code] : [])),
    ),
  ];

  const [holidays, rules, weeklyHours] = await Promise.all([
    holidaySets(records, countryCodes),
    payrollRulesByCountry(records),
    weeklyHoursByCountry(countryCodes),
  ]);

  for (const record of records) {
    if (!record.assignment) continue;

    const countryCode = record.assignment.country_code;

    result.set(
      record.id,
      computePay({
        terms: toPayTerms(record.assignment),
        days: (record.days ?? []).map((day) => ({
          date: day.work_date,
          minutes: hoursToMinutes(Number(day.total_hours)),
          restMinutes: (day.activities ?? [])
            .filter((activity) => activity.holiday_rest)
            .reduce((total, activity) => total + hoursToMinutes(Number(activity.hours)), 0),
        })),
        holidays: holidays.get(countryCode) ?? new Set(),
        payrollRules: rules.get(countryCode) ?? DEFAULT_PAYROLL_RULES,
        weeklyHours: weeklyHoursOn(weeklyHours.get(countryCode) ?? [], record.week_start_date),
      }),
    );
  }

  await repository.insertFrozenPay(
    records
      .filter((record) => record.assignment && FROZEN_STATUSES.includes(record.status))
      .map((record) => {
        const breakdown = result.get(record.id)!;
        return {
          timesheet_id: record.id,
          currency: record.assignment!.currency,
          hourly_rate: breakdown.hourlyRate,
          minutes: breakdown.minutes,
          amount: breakdown.amount,
          breakdown,
        };
      }),
  );

  return result;
}

export async function freezeTimesheetPay(timesheetId: number): Promise<void> {
  try {
    await payForTimesheets([timesheetId]);
  } catch (error) {
    logger.error({ err: error, timesheetId }, 'No fue posible congelar el pago del timesheet');
  }
}

export type PaySummaryView = Omit<PayBreakdown, 'days'>;

export function toPaySummary(breakdown: PayBreakdown): PaySummaryView {
  const { days: _days, ...summary } = breakdown;
  return summary;
}

export type PayAssignmentView = {
  id: number;
  startDate: string;
  endDate: string | null;
  isActive: boolean;
  assignmentCode: string | null;
  payRate: number;
  ratePeriod: RatePeriod;
  rateChanges: { id: number; effectiveFrom: string; payRate: number; ratePeriod: RatePeriod }[];
  currency: string;
  hourlyRate: number;
  payTerms: PayTermsView;
  consultant: { id: number; name: string; email: string } | null;
  project: { id: number; name: string; code: string | null } | null;
  client: { id: number; name: string } | null;
  company: { id: number; name: string } | null;
};

function toPayAssignmentView(record: repository.PayAssignmentRecord): PayAssignmentView {
  const terms = toPayTerms(record);

  return {
    id: record.id,
    startDate: record.start_date,
    endDate: record.end_date,
    isActive: record.is_active,
    assignmentCode: record.assignment_code,
    payRate: terms.payRate,
    ratePeriod: terms.ratePeriod,
    rateChanges: (record.rate_changes ?? [])
      .map((change) => ({
        id: change.id,
        effectiveFrom: change.effective_from,
        payRate: Number(change.pay_rate),
        ratePeriod: ratePeriodOf(change.rate_period),
      }))
      .sort((left, right) => left.effectiveFrom.localeCompare(right.effectiveFrom)),
    currency: record.currency,
    hourlyRate: hourlyRateFor({
      ...terms,
      ...rateOn(terms, new Date().toISOString().slice(0, 10)),
    }),
    payTerms: toPayTermsView(record),
    consultant: record.consultant
      ? {
          id: record.consultant.id,
          name: record.consultant.full_name,
          email: record.consultant.email,
        }
      : null,
    project: record.project
      ? { id: record.project.id, name: record.project.project_name, code: record.project.code }
      : null,
    client: record.project?.client
      ? { id: record.project.client.id, name: record.project.client.client_name }
      : null,
    company: record.project?.client?.company
      ? {
          id: record.project.client.company.id,
          name: record.project.client.company.trade_name,
        }
      : null,
  };
}

export async function listPayAssignments(
  query: ListPayAssignmentsQuery,
): Promise<{ assignments: PayAssignmentView[]; total: number }> {
  const { rows, total } = await repository.findPayAssignments({
    page: query.page,
    pageSize: query.pageSize,
    search: query.search,
    contractType: query.contractType,
    isActive: query.status === 'all' ? undefined : query.status === 'active',
  });

  return { assignments: rows.map(toPayAssignmentView), total };
}

export async function updatePayTerms(
  id: number,
  input: UpdatePayTermsInput,
  actorId: number,
): Promise<PayAssignmentView> {
  const patch = {
    ...toPayTermsColumns(input),
    ...(input.payRate !== undefined ? { pay_rate: input.payRate } : {}),
    ...(input.ratePeriod !== undefined ? { rate_period: input.ratePeriod } : {}),
  };
  const updated = await repository.updateAssignmentPayTerms(id, patch);

  if (!updated) {
    throw ApiError.notFound('La asignacion no existe');
  }

  logger.info(
    { assignmentId: id, updatedBy: actorId, fields: Object.keys(patch) },
    'Condiciones de pago actualizadas',
  );

  return toPayAssignmentView(updated);
}
