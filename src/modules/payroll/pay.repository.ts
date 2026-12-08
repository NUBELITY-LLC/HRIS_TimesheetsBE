import { supabase } from '../../config/supabase.js';
import { logger } from '../../config/logger.js';
import { ApiError } from '../../utils/ApiError.js';
import type { PayTermsColumns } from './pay.schema.js';

export type PayTermsRecord = {
  pay_rate: number;
  currency: string;
  rate_period: string;
  contract_type: string;
  country_code: string;
  hours_divisor: number;
  daily_hours: number;
  overtime_multiplier: number;
  holiday_multiplier: number;
};

export type RateChangeRecord = {
  id: number;
  assignment_id: number;
  effective_from: string;
  pay_rate: number;
  rate_period: string;
  created_at: string;
};

export const RATE_CHANGE_COLUMNS =
  'id, assignment_id, effective_from, pay_rate, rate_period, created_at';

export type TimesheetPayRecord = {
  id: number;
  status: string;
  week_start_date: string;
  week_end_date: string;
  assignment: (PayTermsRecord & { rate_changes: RateChangeRecord[] | null }) | null;
  days:
    | {
        work_date: string;
        total_hours: number;
        activities: { hours: number; holiday_rest: boolean }[] | null;
      }[]
    | null;
};

export const PAY_TERMS_COLUMNS =
  'pay_rate, currency, rate_period, contract_type, country_code, hours_divisor, daily_hours, ' +
  'overtime_multiplier, holiday_multiplier';

function fail(operation: string, error: unknown): never {
  logger.error({ err: error, operation }, 'Fallo de acceso a datos en el modulo payroll');
  throw ApiError.internal('No fue posible completar la operacion, intenta de nuevo');
}

export async function findTimesheetsForPay(ids: number[]): Promise<TimesheetPayRecord[]> {
  if (!ids.length) return [];

  const { data, error } = await supabase
    .from('TIMESHEETS')
    .select(
      `id, status, week_start_date, week_end_date, ` +
        `assignment:PROJECT_ASSIGNMENTS!inner(${PAY_TERMS_COLUMNS}, ` +
        `rate_changes:ASSIGNMENT_RATE_CHANGES(${RATE_CHANGE_COLUMNS})), ` +
        'days:TIMESHEET_DAYS(work_date, total_hours, activities:TIMESHEET_ACTIVITIES(hours, holiday_rest))',
    )
    .in('id', ids);

  if (error) fail('findTimesheetsForPay', error);

  return (data ?? []) as unknown as TimesheetPayRecord[];
}

export async function findHolidayDates(params: {
  countryCodes: string[];
  from: string;
  to: string;
}): Promise<{ country_code: string; holiday_date: string }[]> {
  if (!params.countryCodes.length) return [];

  const { data, error } = await supabase
    .from('HOLIDAYS')
    .select('country_code, holiday_date')
    .in('country_code', params.countryCodes)
    .gte('holiday_date', params.from)
    .lte('holiday_date', params.to);

  if (error) fail('findHolidayDates', error);

  return data ?? [];
}

export type PayrollRulesRecord = {
  country_code: string;
  overtime_multiplier: number;
  overtime_triple_multiplier: number;
  weekly_double_overtime_hours: number | null;
  holiday_multiplier: number;
  sunday_multiplier: number;
  updated_at: string;
};

const PAYROLL_RULES_COLUMNS =
  'country_code, overtime_multiplier, overtime_triple_multiplier, weekly_double_overtime_hours, ' +
  'holiday_multiplier, sunday_multiplier, updated_at';

export async function findPayrollRules(countryCodes?: string[]): Promise<PayrollRulesRecord[]> {
  let query = supabase.from('PAYROLL_COUNTRY_RULES').select(PAYROLL_RULES_COLUMNS);

  if (countryCodes) {
    if (!countryCodes.length) return [];
    query = query.in('country_code', countryCodes);
  }

  const { data, error } = await query.order('country_code', { ascending: true });

  if (error) fail('findPayrollRules', error);

  return (data ?? []) as unknown as PayrollRulesRecord[];
}

export async function upsertPayrollRules(
  row: Omit<PayrollRulesRecord, 'updated_at'> & { updated_by: number },
): Promise<PayrollRulesRecord> {
  const { data, error } = await supabase
    .from('PAYROLL_COUNTRY_RULES')
    .upsert({ ...row, updated_at: new Date().toISOString() }, { onConflict: 'country_code' })
    .select(PAYROLL_RULES_COLUMNS)
    .single();

  if (error) fail('upsertPayrollRules', error);

  return data as unknown as PayrollRulesRecord;
}

export type PayAssignmentRecord = PayTermsRecord & {
  id: number;
  rate_changes: RateChangeRecord[] | null;
  start_date: string;
  end_date: string | null;
  is_active: boolean;
  assignment_code: string | null;
  consultant: { id: number; full_name: string; email: string } | null;
  project: {
    id: number;
    project_name: string;
    code: string | null;
    client: {
      id: number;
      client_name: string;
      company: { id: number; trade_name: string } | null;
    } | null;
  } | null;
};

const PAY_ASSIGNMENT_COLUMNS =
  `id, start_date, end_date, is_active, assignment_code, ${PAY_TERMS_COLUMNS}, ` +
  `rate_changes:ASSIGNMENT_RATE_CHANGES(${RATE_CHANGE_COLUMNS}), ` +
  'consultant:USERS!inner(id, full_name, email), ' +
  'project:PROJECTS!inner(id, project_name, code, ' +
  'client:CLIENTS!inner(id, client_name, company:COMPANIES(id, trade_name)))';

function escapeLikePattern(value: string): string {
  return value.replace(/[\\%_]/g, (char) => `\\${char}`);
}

export async function findPayAssignments(filters: {
  page: number;
  pageSize: number;
  search?: string;
  contractType?: string;
  isActive?: boolean;
}): Promise<{ rows: PayAssignmentRecord[]; total: number }> {
  let query = supabase
    .from('PROJECT_ASSIGNMENTS')
    .select(PAY_ASSIGNMENT_COLUMNS, { count: 'exact' });

  if (filters.isActive !== undefined) query = query.eq('is_active', filters.isActive);
  if (filters.contractType) query = query.eq('contract_type', filters.contractType);
  if (filters.search) {
    query = query.ilike('consultant.full_name', `%${escapeLikePattern(filters.search)}%`);
  }

  const from = (filters.page - 1) * filters.pageSize;

  const { data, error, count } = await query
    .order('project_id', { ascending: true })
    .order('id', { ascending: true })
    .range(from, from + filters.pageSize - 1);

  if (error) fail('findPayAssignments', error);

  return { rows: (data ?? []) as unknown as PayAssignmentRecord[], total: count ?? 0 };
}

export async function updateAssignmentPayTerms(
  id: number,
  patch: PayTermsColumns & { pay_rate?: number; rate_period?: string },
): Promise<PayAssignmentRecord | null> {
  const { data, error } = await supabase
    .from('PROJECT_ASSIGNMENTS')
    .update(patch)
    .eq('id', id)
    .select(PAY_ASSIGNMENT_COLUMNS)
    .maybeSingle();

  if (error) fail('updateAssignmentPayTerms', error);

  return (data as unknown as PayAssignmentRecord | null) ?? null;
}

export type FrozenPayRecord = {
  timesheet_id: number;
  breakdown: unknown;
};

export async function findFrozenPay(timesheetIds: number[]): Promise<FrozenPayRecord[]> {
  if (!timesheetIds.length) return [];

  const { data, error } = await supabase
    .from('TIMESHEET_PAY')
    .select('timesheet_id, breakdown')
    .in('timesheet_id', timesheetIds);

  if (error) fail('findFrozenPay', error);

  return (data ?? []) as FrozenPayRecord[];
}

export async function insertFrozenPay(
  rows: {
    timesheet_id: number;
    currency: string;
    hourly_rate: number;
    minutes: number;
    amount: number;
    breakdown: unknown;
  }[],
): Promise<void> {
  if (!rows.length) return;

  const { error } = await supabase
    .from('TIMESHEET_PAY')
    .upsert(rows, { onConflict: 'timesheet_id', ignoreDuplicates: true });

  if (error) fail('insertFrozenPay', error);
}

export async function findRateChanges(assignmentId: number): Promise<RateChangeRecord[]> {
  const { data, error } = await supabase
    .from('ASSIGNMENT_RATE_CHANGES')
    .select(RATE_CHANGE_COLUMNS)
    .eq('assignment_id', assignmentId)
    .order('effective_from', { ascending: true });

  if (error) fail('findRateChanges', error);

  return (data ?? []) as RateChangeRecord[];
}

export async function insertRateChange(row: {
  assignment_id: number;
  effective_from: string;
  pay_rate: number;
  rate_period: string;
  created_by: number;
}): Promise<RateChangeRecord> {
  const { data, error } = await supabase
    .from('ASSIGNMENT_RATE_CHANGES')
    .insert(row)
    .select(RATE_CHANGE_COLUMNS)
    .single();

  if (error) {
    if ((error as { code?: string }).code === '23505') {
      throw new ApiError(409, 'Ya existe un cambio de tarifa con esa fecha', 'RATE_CHANGE_DUPLICATED', {
        field: 'effectiveFrom',
      });
    }
    fail('insertRateChange', error);
  }

  return data as RateChangeRecord;
}

export async function deleteRateChange(id: number, assignmentId: number): Promise<boolean> {
  const { data, error } = await supabase
    .from('ASSIGNMENT_RATE_CHANGES')
    .delete()
    .eq('id', id)
    .eq('assignment_id', assignmentId)
    .select('id');

  if (error) fail('deleteRateChange', error);

  return (data ?? []).length > 0;
}

export type WeeklyHoursRecord = {
  id: number;
  country_code: string;
  effective_from: string;
  weekly_hours: number;
  created_at: string;
};

const WEEKLY_HOURS_COLUMNS = 'id, country_code, effective_from, weekly_hours, created_at';

export async function findWeeklyHours(countryCodes?: string[]): Promise<WeeklyHoursRecord[]> {
  let query = supabase.from('PAYROLL_WEEKLY_HOURS').select(WEEKLY_HOURS_COLUMNS);

  if (countryCodes) {
    if (!countryCodes.length) return [];
    query = query.in('country_code', countryCodes);
  }

  const { data, error } = await query
    .order('country_code', { ascending: true })
    .order('effective_from', { ascending: true });

  if (error) fail('findWeeklyHours', error);

  return (data ?? []) as unknown as WeeklyHoursRecord[];
}

export async function insertWeeklyHours(row: {
  country_code: string;
  effective_from: string;
  weekly_hours: number;
  created_by: number;
}): Promise<WeeklyHoursRecord> {
  const { data, error } = await supabase
    .from('PAYROLL_WEEKLY_HOURS')
    .insert(row)
    .select(WEEKLY_HOURS_COLUMNS)
    .single();

  if (error) {
    if ((error as { code?: string }).code === '23505') {
      throw new ApiError(
        409,
        'Ya existe un limite de horas con esa fecha para el pais',
        'WEEKLY_HOURS_DUPLICATED',
        { field: 'effectiveFrom' },
      );
    }
    fail('insertWeeklyHours', error);
  }

  return data as unknown as WeeklyHoursRecord;
}

export async function deleteWeeklyHours(id: number, countryCode: string): Promise<boolean> {
  const { data, error } = await supabase
    .from('PAYROLL_WEEKLY_HOURS')
    .delete()
    .eq('id', id)
    .eq('country_code', countryCode)
    .select('id');

  if (error) fail('deleteWeeklyHours', error);

  return (data ?? []).length > 0;
}

export type LegalWeeklyHoursRecord = {
  country_code: string;
  effective_from: string;
  weekly_hours: number;
};

export async function findLegalWeeklyHours(
  countryCodes?: string[],
): Promise<LegalWeeklyHoursRecord[]> {
  let query = supabase
    .from('PAYROLL_LEGAL_WEEKLY_HOURS')
    .select('country_code, effective_from, weekly_hours');

  if (countryCodes) {
    if (!countryCodes.length) return [];
    query = query.in('country_code', countryCodes);
  }

  const { data, error } = await query
    .order('country_code', { ascending: true })
    .order('effective_from', { ascending: true });

  if (error) fail('findLegalWeeklyHours', error);

  return (data ?? []) as unknown as LegalWeeklyHoursRecord[];
}
