FROM nodered/node-red:4.1.10-22

WORKDIR /usr/src/node-red
RUN mkdir -p /usr/src/node-red/config /data/nodes

COPY settings.js /usr/src/node-red/config/settings.js

# Copy entrypoint script and ensure it has the right permissions
COPY --chmod=755 entrypoint.sh /usr/src/node-red/entrypoint.sh

# Copy _your_ Node-RED project files into place if you do not later mount /data
# as an external volume. With a mounted /data volume, keep flows and credentials
# on the mounted volume instead.
# COPY flows_cred.json /data/flows_cred.json
# COPY flows.json /data/flows.json

EXPOSE 1880

ENTRYPOINT ["/usr/src/node-red/entrypoint.sh"]
CMD ["npm", "start", "--", "--userDir", "/data", "--settings", "/usr/src/node-red/config/settings.js"]
