import type { FastifyInstance, FastifyRequest, FastifyReply } from 'fastify';
import type {} from '../plugins/jwt-auth.js';

interface PullQuery {
  since_version?: string;
  since_timestamp?: string;
  limit?: string;
}

/** The checkpoint is the last delivered row, including deleted products. */
export function registerSyncPull(fastify: FastifyInstance): void {
  fastify.get<{ Querystring: PullQuery }>(
    '/api/v1/sync/pull',
    { preHandler: async (request, reply) => fastify.requireAuth(request, reply) },
    async (request: FastifyRequest<{ Querystring: PullQuery }>, reply: FastifyReply) => {
      const tenantId = request.user!.tenant_id;
      const sinceVersion = Number(request.query.since_version ?? '0');
      const requestedLimit = Number(request.query.limit ?? '5000');
      const sinceTimestamp = request.query.since_timestamp ?? null;
      if (!Number.isSafeInteger(sinceVersion) || sinceVersion < 0 ||
          !Number.isSafeInteger(requestedLimit) || requestedLimit < 1 ||
          (sinceTimestamp !== null && !Number.isFinite(Date.parse(sinceTimestamp)))) {
        return reply.status(400).send({ error: 'Invalid sync checkpoint, timestamp or limit' });
      }
      const limit = Math.min(requestedLimit, 5000);

      // Capture BEFORE reading categories so concurrent changes are read again
      // next time. The client keeps its old timestamp until every page is saved.
      const syncTimestamp = new Date().toISOString();
      try {
        const { rows: categories } = await fastify.pg.query(
          `SELECT id, name, updated_at, is_deleted
           FROM categories
           WHERE tenant_id = $1
             AND ($2 = 0 OR updated_at > $3::timestamptz)`,
          [tenantId, sinceVersion, sinceTimestamp ?? '1970-01-01T00:00:00Z'],
        );
        const { rows } = await fastify.pg.query(
          `SELECT id, sku, name, category_id, price, stock_quantity, barcode,
                  image_url, version, updated_at, is_deleted
           FROM products
           WHERE tenant_id = $1 AND version > $2
           ORDER BY version ASC
           LIMIT $3`,
          [tenantId, sinceVersion, limit + 1],
        );
        const products = rows.slice(0, limit);
        const latestVersion = products.length
          ? Number(products[products.length - 1].version)
          : sinceVersion;
        return reply.send({
          sync_timestamp: syncTimestamp,
          latest_version: latestVersion,
          has_more: rows.length > limit,
          changes: {
            products: {
              updated: products.filter((p) => !p.is_deleted),
              deleted_ids: products.filter((p) => p.is_deleted).map((p) => p.id),
            },
            categories: {
              updated: categories.filter((c) => !c.is_deleted),
              deleted_ids: categories.filter((c) => c.is_deleted).map((c) => c.id),
            },
          },
        });
      } catch (error) {
        fastify.log.error(error);
        return reply.status(500).send({ error: 'Failed to fetch delta updates' });
      }
    },
  );
}
