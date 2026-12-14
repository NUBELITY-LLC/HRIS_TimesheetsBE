import { ApiError } from '../../utils/ApiError.js';
import { ROLE_CONSULTANT, ROLE_EMPLOYEE, ROLE_MANAGER } from '../../utils/roles.js';
import { payForTimesheets } from '../payroll/pay.service.js';
import type { PayBreakdown, PayBucket, PayLine } from '../payroll/pay.rules.js';
import { hoursToMinutes, minutesToHours } from '../timesheets/timesheets.rules.js';
import type { TimesheetStatus } from '../../types/database.types.js';
import type { ExportedFile } from '../timesheets/timesheets.export.js';
import * as repository from './reports.repository.js';
import { renderCompanyReport, renderHoursReport } from './reports.export.js';
import {
  rangeDays,
  type CompanyExportQuery,
  type CompanyReportQuery,
  type HoursExportQuery,
  type HoursReportQuery,
  type ListPeopleQuery,
} from './reports.schema.js';

export const REPORTABLE_ROLE_CODES = [ROLE_CONSULTANT, ROLE_EMPLOYEE, ROLE_MANAGER];

export const REPORTABLE_STATUSES: TimesheetStatus[] = [
  'SUBMITTED',
  'IN_REVIEW',
  'APPROVED',
  'CLOSED',
  'PAID',
];

export type PersonView = {
  id: number;
  fullName: string;
  userName: string;
  email: string;
  jobTitle: string | null;
  isActive: boolean;
  roleCode: string;
  roleName: string;
};

export type ReportActivityView = {
  lineNo: number;
  minutes: number;
  hours: number;
  activity: string;
  holidayRest: boolean;
};

export type ReportEntryBase = {
  timesheetId: number;
  submissionCode: string | null;
  status: TimesheetStatus;
  weekStart: string;
  weekEnd: string;
  minutes: number;
  hours: number;
  project: { id: number; name: string; code: string | null } | null;
  client: { id: number; name: string } | null;
  company: { id: number; name: string } | null;
  assignmentCode: string | null;
  regularMinutes: number;
  overtimeMinutes: number;
  activities: ReportActivityView[];
};

export type ReportEntryPay = {
  payRate: number;
  hourlyRate: number;
  currency: string;
  amount: number;
  lines: PayLine[];
};

export type ReportEntryWithPay = ReportEntryBase & ReportEntryPay;

export type ReportEntryView = ReportEntryBase & Partial<ReportEntryPay>;

export type ReportDayView = {
  date: string;
  minutes: number;
  hours: number;
  regularMinutes: number;
  overtimeMinutes: number;
  amount?: number;
  entries: ReportEntryView[];
};

export type ReportTotalView = { currency: string; amount: number };

export type CompanyPersonView = {
  id: number;
  fullName: string;
  jobTitle: string | null;
  minutes: number;
  hours: number;
  regularMinutes: number;
  overtimeMinutes: number;
  workedDays: number;
  hourlyRates: number[];
  totals: ReportTotalView[];
};

export type CompanyProjectView = {
  id: number;
  name: string;
  code: string | null;
  isClosed: boolean;
  clientName: string;
  minutes: number;
  hours: number;
  regularMinutes: number;
  overtimeMinutes: number;
  totals: ReportTotalView[];
  people: CompanyPersonView[];
};

export type CompanyDayView = {
  date: string;
  minutes: number;
  hours: number;
  regularMinutes: number;
  overtimeMinutes: number;
  totals: ReportTotalView[];
};

export type CompanyReportView = {
  company: { id: number; name: string };
  from: string;
  to: string;
  rangeDays: number;
  totalMinutes: number;
  totalHours: number;
  regularMinutes: number;
  overtimeMinutes: number;
  peopleCount: number;
  projectCount: number;
  includesPay: boolean;
  totals: ReportTotalView[];
  days: CompanyDayView[];
  projects: CompanyProjectView[];
  people: CompanyPersonView[];
  options: CompanyFilterOptionsView;
};

export type CompanyFilterOptionsView = {
  projects: { id: number; name: string; code: string | null }[];
  people: { id: number; fullName: string }[];
};

export type ScopeCompanyView = { id: number; name: string };

export type ScopeProjectView = {
  id: number;
  name: string;
  code: string | null;
  isClosed: boolean;
  clientName: string;
  companyId: number;
};

export type ReportScopesView = {
  companies: ScopeCompanyView[];
  projects: ScopeProjectView[];
};

export type HoursReportView = {
  person: PersonView;
  from: string;
  to: string;
  rangeDays: number;
  workedDays: number;
  totalMinutes: number;
  totalHours: number;
  regularMinutes: number;
  overtimeMinutes: number;
  includesPay: boolean;
  totals: ReportTotalView[];
  days: ReportDayView[];
};

export type HoursReportOptions = { includePay: boolean };

const OVERTIME_BUCKETS: ReadonlySet<PayBucket> = new Set(['OVERTIME', 'OVERTIME_TRIPLE']);

function overtimeOf(lines: PayLine[]): number {
  return lines.reduce(
    (total, line) => (OVERTIME_BUCKETS.has(line.bucket) ? total + line.minutes : total),
    0,
  );
}

function toPersonView(record: repository.PersonRecord): PersonView {
  return {
    id: record.id,
    fullName: record.full_name,
    userName: record.user_name,
    email: record.email,
    jobTitle: record.job_title,
    isActive: record.is_active,
    roleCode: record.role?.code ?? '',
    roleName: record.role?.name ?? '',
  };
}

function activeFilter(status: ListPeopleQuery['status']): boolean | undefined {
  if (status === 'active') return true;
  if (status === 'inactive') return false;
  return undefined;
}

export async function listPeople(
  query: ListPeopleQuery,
): Promise<{ people: PersonView[]; total: number }> {
  const roleIds = await repository.findRoleIdsByCodes(REPORTABLE_ROLE_CODES);

  if (!roleIds.length) return { people: [], total: 0 };

  const scoped = Boolean(query.companyId || query.projectId);
  const personIds = scoped
    ? await repository.findPersonIdsInScope({
        companyId: query.companyId,
        projectId: query.projectId,
      })
    : undefined;

  if (personIds && !personIds.length) return { people: [], total: 0 };

  const { rows, total } = await repository.findPeople({
    roleIds,
    page: query.page,
    pageSize: query.pageSize,
    search: query.search,
    isActive: activeFilter(query.status),
    personIds,
  });

  return { people: rows.map(toPersonView), total };
}

export async function listScopes(): Promise<ReportScopesView> {
  const records = await repository.findScopeProjects();
  const companies = new Map<number, ScopeCompanyView>();
  const projects: ScopeProjectView[] = [];

  for (const record of records) {
    const company = record.client?.company;
    if (!company) continue;

    companies.set(company.id, { id: company.id, name: company.trade_name });
    projects.push({
      id: record.id,
      name: record.project_name,
      code: record.code,
      isClosed: record.status === 'CLOSED',
      clientName: record.client?.client_name ?? '',
      companyId: company.id,
    });
  }

  return {
    companies: [...companies.values()].sort((left, right) =>
      left.name.localeCompare(right.name),
    ),
    projects,
  };
}

function toEntryView(
  record: repository.ReportDayRecord,
  pay: PayBreakdown | undefined,
): ReportEntryWithPay | null {
  const timesheet = record.timesheet;
  if (!timesheet) return null;

  const assignment = timesheet.assignment;
  const project = assignment?.project ?? null;
  const minutes = hoursToMinutes(record.total_hours);
  const hours = minutesToHours(minutes);
  const payRate = Number(assignment?.pay_rate ?? 0);
  const dayPay = pay?.days.find((day) => day.date === record.work_date);
  const lines = dayPay?.lines ?? [];
  const overtimeMinutes = Math.min(minutes, overtimeOf(lines));

  return {
    timesheetId: timesheet.id,
    submissionCode: timesheet.submission_code,
    status: timesheet.status,
    weekStart: timesheet.week_start_date,
    weekEnd: timesheet.week_end_date,
    minutes,
    hours,
    project: project
      ? { id: project.id, name: project.project_name, code: project.code }
      : null,
    client: project?.client
      ? { id: project.client.id, name: project.client.client_name }
      : null,
    company: project?.client?.company
      ? { id: project.client.company.id, name: project.client.company.trade_name }
      : null,
    assignmentCode: assignment?.assignment_code ?? null,
    regularMinutes: minutes - overtimeMinutes,
    overtimeMinutes,
    payRate,
    hourlyRate: dayPay?.hourlyRate ?? pay?.hourlyRate ?? 0,
    currency: assignment?.currency ?? '',
    amount: dayPay?.amount ?? 0,
    lines,
    activities: (record.activities ?? [])
      .slice()
      .sort((left, right) => left.line_no - right.line_no)
      .map((activity) => {
        const activityMinutes = hoursToMinutes(Number(activity.hours));
        return {
          lineNo: activity.line_no,
          minutes: activityMinutes,
          hours: minutesToHours(activityMinutes),
          activity: activity.activity,
          holidayRest: activity.holiday_rest,
        };
      }),
  };
}

type DayTally = {
  minutes: number;
  regular: number;
  overtime: number;
  amount: number;
  entries: ReportEntryWithPay[];
};

function withoutPay(entry: ReportEntryWithPay): ReportEntryView {
  const {
    payRate: _payRate,
    hourlyRate: _hourlyRate,
    currency: _currency,
    amount: _amount,
    lines: _lines,
    ...rest
  } = entry;
  return rest;
}

export async function getHoursReport(
  query: HoursReportQuery,
  options: HoursReportOptions,
): Promise<HoursReportView> {
  const person = await repository.findPersonById(query.userId);

  if (!person || !REPORTABLE_ROLE_CODES.includes(person.role?.code ?? '')) {
    throw ApiError.notFound('El colaborador no existe o no reporta horas');
  }

  const records = await repository.findReportDays({
    consultantId: query.userId,
    from: query.from,
    to: query.to,
    statuses: REPORTABLE_STATUSES,
    companyId: query.companyId,
    projectId: query.projectId,
  });

  const pay = await payForTimesheets(
    records.flatMap((record) => (record.timesheet ? [record.timesheet.id] : [])),
  );
  const byDate = new Map<string, DayTally>();
  const byCurrency = new Map<string, number>();

  for (const record of records) {
    const entry = toEntryView(record, record.timesheet ? pay.get(record.timesheet.id) : undefined);
    if (!entry) continue;

    const day = byDate.get(record.work_date) ?? {
      minutes: 0,
      regular: 0,
      overtime: 0,
      amount: 0,
      entries: [],
    };

    day.minutes += entry.minutes;
    day.regular += entry.regularMinutes;
    day.overtime += entry.overtimeMinutes;
    day.amount += entry.amount;
    day.entries.push(entry);
    byDate.set(record.work_date, day);
    addAmount(byCurrency, entry.currency, entry.amount);
  }

  const { includePay } = options;
  const days: ReportDayView[] = [...byDate.entries()]
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([date, day]) => ({
      date,
      minutes: day.minutes,
      hours: minutesToHours(day.minutes),
      regularMinutes: day.regular,
      overtimeMinutes: day.overtime,
      ...(includePay ? { amount: Number(day.amount.toFixed(2)) } : {}),
      entries: includePay ? day.entries : day.entries.map(withoutPay),
    }));

  const sum = (pick: (day: ReportDayView) => number) =>
    days.reduce((total, day) => total + pick(day), 0);
  const totalMinutes = sum((day) => day.minutes);

  return {
    person: toPersonView(person),
    from: query.from,
    to: query.to,
    rangeDays: rangeDays(query.from, query.to),
    workedDays: days.length,
    totalMinutes,
    totalHours: minutesToHours(totalMinutes),
    regularMinutes: sum((day) => day.regularMinutes),
    overtimeMinutes: sum((day) => day.overtimeMinutes),
    includesPay: includePay,
    totals: includePay ? toTotals(byCurrency) : [],
    days,
  };
}

const PAY_BATCH_SIZE = 200;

async function payInBatches(ids: number[]): Promise<Map<number, PayBreakdown>> {
  const unique = [...new Set(ids)];
  const result = new Map<number, PayBreakdown>();

  for (let start = 0; start < unique.length; start += PAY_BATCH_SIZE) {
    const batch = await payForTimesheets(unique.slice(start, start + PAY_BATCH_SIZE));
    for (const [id, pay] of batch) result.set(id, pay);
  }

  return result;
}

function addAmount(totals: Map<string, number>, currency: string, amount: number): void {
  if (!currency) return;
  totals.set(currency, (totals.get(currency) ?? 0) + amount);
}

function toTotals(totals: Map<string, number>): ReportTotalView[] {
  return [...totals.entries()]
    .map(([currency, amount]) => ({ currency, amount: Number(amount.toFixed(2)) }))
    .sort((left, right) => left.currency.localeCompare(right.currency));
}

type PersonAccumulator = {
  id: number;
  fullName: string;
  jobTitle: string | null;
  minutes: number;
  overtime: number;
  dates: Set<string>;
  rates: Set<number>;
  totals: Map<string, number>;
};

type ProjectAccumulator = {
  id: number;
  name: string;
  code: string | null;
  isClosed: boolean;
  clientName: string;
  minutes: number;
  overtime: number;
  totals: Map<string, number>;
  people: Map<number, PersonAccumulator>;
};

type DayAccumulator = { minutes: number; overtime: number; totals: Map<string, number> };

function splitHours(minutes: number, overtime: number) {
  return {
    minutes,
    hours: minutesToHours(minutes),
    regularMinutes: minutes - overtime,
    overtimeMinutes: overtime,
  };
}

function newPersonAccumulator(consultant: {
  id: number;
  full_name: string;
  job_title: string | null;
}): PersonAccumulator {
  return {
    id: consultant.id,
    fullName: consultant.full_name,
    jobTitle: consultant.job_title,
    minutes: 0,
    overtime: 0,
    dates: new Set(),
    rates: new Set(),
    totals: new Map(),
  };
}

function toCompanyPeople(people: Iterable<PersonAccumulator>): CompanyPersonView[] {
  return [...people]
    .sort(
      (left, right) => right.minutes - left.minutes || left.fullName.localeCompare(right.fullName),
    )
    .map((person) => ({
      id: person.id,
      fullName: person.fullName,
      jobTitle: person.jobTitle,
      ...splitHours(person.minutes, person.overtime),
      workedDays: person.dates.size,
      hourlyRates: [...person.rates].sort((left, right) => left - right),
      totals: toTotals(person.totals),
    }));
}

export type CompanyEntry = {
  date: string;
  projectName: string;
  projectCode: string | null;
  clientName: string;
  assignmentCode: string | null;
  consultantName: string;
  status: TimesheetStatus;
  minutes: number;
  regularMinutes: number;
  overtimeMinutes: number;
  hourlyRate?: number;
  currency?: string;
  amount?: number;
};

function companyPeopleWithoutPay(people: CompanyPersonView[]): CompanyPersonView[] {
  return people.map((person) => ({ ...person, hourlyRates: [], totals: [] }));
}

function companyReportWithoutPay(report: CompanyReportView): CompanyReportView {
  return {
    ...report,
    includesPay: false,
    totals: [],
    days: report.days.map((day) => ({ ...day, totals: [] })),
    projects: report.projects.map((project) => ({
      ...project,
      totals: [],
      people: companyPeopleWithoutPay(project.people),
    })),
    people: companyPeopleWithoutPay(report.people),
  };
}

function companyEntryWithoutPay(entry: CompanyEntry): CompanyEntry {
  const { hourlyRate: _hourlyRate, currency: _currency, amount: _amount, ...rest } = entry;
  return rest;
}

export async function getCompanyReport(
  query: CompanyReportQuery,
  options: HoursReportOptions,
): Promise<CompanyReportView> {
  return (await buildCompanyReport(query, options)).report;
}

export async function buildCompanyReport(
  query: CompanyReportQuery,
  options: HoursReportOptions,
): Promise<{ report: CompanyReportView; entries: CompanyEntry[] }> {
  const company = await repository.findCompanyById(query.companyId);

  if (!company) {
    throw ApiError.notFound('La empresa no existe');
  }

  const records = await repository.findCompanyReportDays({
    companyId: query.companyId,
    from: query.from,
    to: query.to,
    statuses: REPORTABLE_STATUSES,
  });

  const pay = await payInBatches(
    records.flatMap((record) => (record.timesheet ? [record.timesheet.id] : [])),
  );

  const projects = new Map<number, ProjectAccumulator>();
  const projectOptions = new Map<number, CompanyFilterOptionsView['projects'][number]>();
  const peopleOptions = new Map<number, CompanyFilterOptionsView['people'][number]>();
  const days = new Map<string, DayAccumulator>();
  const people = new Map<number, PersonAccumulator>();
  const totals = new Map<string, number>();
  const entries: CompanyEntry[] = [];
  let totalMinutes = 0;
  let totalOvertime = 0;

  for (const record of records) {
    const entry = toEntryView(record, record.timesheet ? pay.get(record.timesheet.id) : undefined);
    const consultant = record.timesheet?.assignment?.consultant;
    if (!entry || !entry.project || !consultant) continue;

    projectOptions.set(entry.project.id, {
      id: entry.project.id,
      name: entry.project.name,
      code: entry.project.code,
    });
    peopleOptions.set(consultant.id, { id: consultant.id, fullName: consultant.full_name });

    if (query.projectId && entry.project.id !== query.projectId) continue;
    if (query.userId && consultant.id !== query.userId) continue;

    const project = projects.get(entry.project.id) ?? {
      id: entry.project.id,
      name: entry.project.name,
      code: entry.project.code,
      isClosed: record.timesheet?.assignment?.project?.status === 'CLOSED',
      clientName: entry.client?.name ?? '',
      minutes: 0,
      overtime: 0,
      totals: new Map(),
      people: new Map(),
    };
    projects.set(project.id, project);

    const person = project.people.get(consultant.id) ?? newPersonAccumulator(consultant);
    project.people.set(person.id, person);

    const companyPerson = people.get(consultant.id) ?? newPersonAccumulator(consultant);
    people.set(companyPerson.id, companyPerson);

    const day = days.get(record.work_date) ?? { minutes: 0, overtime: 0, totals: new Map() };
    days.set(record.work_date, day);

    for (const target of [person, companyPerson]) {
      target.dates.add(record.work_date);
      if (entry.hourlyRate) target.rates.add(entry.hourlyRate);
    }
    for (const target of [person, companyPerson, project, day]) {
      target.minutes += entry.minutes;
      target.overtime += entry.overtimeMinutes;
    }
    totalMinutes += entry.minutes;
    totalOvertime += entry.overtimeMinutes;

    for (const target of [
      person.totals,
      companyPerson.totals,
      project.totals,
      day.totals,
      totals,
    ]) {
      addAmount(target, entry.currency, entry.amount);
    }

    entries.push({
      date: record.work_date,
      projectName: entry.project.name,
      projectCode: entry.project.code,
      clientName: entry.client?.name ?? '',
      assignmentCode: entry.assignmentCode,
      consultantName: consultant.full_name,
      status: entry.status,
      minutes: entry.minutes,
      regularMinutes: entry.regularMinutes,
      overtimeMinutes: entry.overtimeMinutes,
      hourlyRate: entry.hourlyRate,
      currency: entry.currency,
      amount: entry.amount,
    });
  }

  const report: CompanyReportView = {
    company: { id: company.id, name: company.trade_name },
    from: query.from,
    to: query.to,
    rangeDays: rangeDays(query.from, query.to),
    totalMinutes,
    totalHours: minutesToHours(totalMinutes),
    regularMinutes: totalMinutes - totalOvertime,
    overtimeMinutes: totalOvertime,
    peopleCount: people.size,
    projectCount: projects.size,
    includesPay: true,
    totals: toTotals(totals),
    days: [...days.entries()]
      .sort(([left], [right]) => left.localeCompare(right))
      .map(([date, value]) => ({
        date,
        ...splitHours(value.minutes, value.overtime),
        totals: toTotals(value.totals),
      })),
    projects: [...projects.values()]
      .sort((left, right) => right.minutes - left.minutes || left.name.localeCompare(right.name))
      .map((project) => ({
        id: project.id,
        name: project.name,
        code: project.code,
        isClosed: project.isClosed,
        clientName: project.clientName,
        ...splitHours(project.minutes, project.overtime),
        totals: toTotals(project.totals),
        people: toCompanyPeople(project.people.values()),
      })),
    people: toCompanyPeople(people.values()),
    options: {
      projects: [...projectOptions.values()].sort((left, right) =>
        left.name.localeCompare(right.name),
      ),
      people: [...peopleOptions.values()].sort((left, right) =>
        left.fullName.localeCompare(right.fullName),
      ),
    },
  };

  entries.sort(
    (left, right) =>
      left.date.localeCompare(right.date) ||
      left.projectName.localeCompare(right.projectName) ||
      left.consultantName.localeCompare(right.consultantName),
  );

  if (options.includePay) return { report, entries };

  return {
    report: companyReportWithoutPay(report),
    entries: entries.map(companyEntryWithoutPay),
  };
}

export async function exportHoursReport(
  query: HoursExportQuery,
  options: HoursReportOptions,
): Promise<ExportedFile> {
  const [report, scopes] = await Promise.all([getHoursReport(query, options), listScopes()]);

  const file = await renderHoursReport(
    report,
    {
      companyName:
        scopes.companies.find((company) => company.id === query.companyId)?.name ?? null,
      projectName:
        scopes.projects.find((project) => project.id === query.projectId)?.name ?? null,
      includeActivities: query.activities,
    },
    query.format,
  );

  return {
    ...file,
    label: `Reporte de horas de ${report.person.fullName}`,
    records: report.days.length,
  };
}

export async function exportCompanyReport(
  query: CompanyExportQuery,
  options: HoursReportOptions,
): Promise<ExportedFile> {
  const { report, entries } = await buildCompanyReport(query, options);

  const file = await renderCompanyReport(
    report,
    entries,
    {
      byProject: query.byProject,
      byPerson: query.byPerson,
      groupBy: query.groupBy,
      projectName:
        report.options.projects.find((project) => project.id === query.projectId)?.name ?? null,
      personName:
        report.options.people.find((person) => person.id === query.userId)?.fullName ?? null,
    },
    query.format,
  );

  return {
    ...file,
    label: `Reporte de la empresa ${report.company.name}`,
    records: entries.length,
  };
}
