-- migrate:up
alter type transfer_recipient
add value 'Good Food Institute';

alter type transfer_recipient
add value 'The Humane League';

-- migrate:down
