import type { Request, Response } from 'express';
import { ApiError } from '../../utils/ApiError.js';
import { buildPagination, ok, paginated } from '../../utils/httpResponse.js';
import { PERMISSION_PAYROLL_MANAGE } from '../../utils/permissions.js';
import { loadPermissions } from '../../middlewares/auth.js';
import { validatedQuery } from '../../middlewares/validate.js';
import { recordDataExport } from '../../utils/dataExports.js';
import { sendExportedFile } from '../timesheets/timesheets.controller.js';
import * as reportsService from './reports.service.js';
import type {
  CompanyExportQuery,
  CompanyReportQuery,
  HoursExportQuery,
  HoursReportQuery,
  ListPeopleQuery,
} from './reports.schema.js';

async function includesPay(req: Request, requested: boolean): Promise<boolean> {
  if (!req.user) {
    throw ApiError.unauthorized();
  }
  if (!requested) return false;

  const granted = await loadPermissions(req.user);
  return granted.includes(PERMISSION_PAYROLL_MANAGE);
}

export async function listPeople(_req: Request, res: Response): Promise<void> {
  const query = validatedQuery<ListPeopleQuery>(res);
  const { people, total } = await reportsService.listPeople(query);

  paginated(res, people, buildPagination(query.page, query.pageSize, total));
}

export async function hoursReport(req: Request, res: Response): Promise<void> {
  const query = validatedQuery<HoursReportQuery>(res);
  const report = await reportsService.getHoursReport(query, {
    includePay: await includesPay(req, query.amounts),
  });

  ok(res, { report });
}

export async function listScopes(_req: Request, res: Response): Promise<void> {
  const scopes = await reportsService.listScopes();

  ok(res, scopes);
}

export async function companyReport(req: Request, res: Response): Promise<void> {
  const query = validatedQuery<CompanyReportQuery>(res);
  const report = await reportsService.getCompanyReport(query, {
    includePay: await includesPay(req, query.amounts),
  });

  ok(res, { report });
}

export async function exportHoursReport(req: Request, res: Response): Promise<void> {
  const query = validatedQuery<HoursExportQuery>(res);
  const file = await reportsService.exportHoursReport(query, {
    includePay: await includesPay(req, query.amounts),
  });
  await recordDataExport({
    kind: 'HOURS_REPORT',
    label: file.label ?? file.fileName,
    records: file.records,
    format: query.format,
    filters: query,
  });
  sendExportedFile(res, file);
}

export async function exportCompanyReport(req: Request, res: Response): Promise<void> {
  const query = validatedQuery<CompanyExportQuery>(res);
  const file = await reportsService.exportCompanyReport(query, {
    includePay: await includesPay(req, query.amounts),
  });
  await recordDataExport({
    kind: 'COMPANY_REPORT',
    label: file.label ?? file.fileName,
    records: file.records,
    format: query.format,
    filters: query,
  });
  sendExportedFile(res, file);
}
